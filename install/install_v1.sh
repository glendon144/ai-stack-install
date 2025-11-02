#!/usr/bin/env bash
set -euo pipefail

# --- Config: edit these to taste ---
APP_USER="${SUDO_USER:-$USER}"
APP_HOME="/home/${APP_USER}"
SRC_DIR="${APP_HOME}/src"
REPOS=(
  "https://github.com/Glendon144/funkit.git"
  "https://github.com/Glendon144/pikit.git"
  "https://github.com/Glendon144/ai_navigator.git"
)
LLAMA_DIR="${APP_HOME}/llama.cpp"
PY_ENV="${APP_HOME}/ai-stack.env"
HF_MODEL="mistralai/Mistral-7B-Instruct-v0.2"   # requires HF token
MODEL_DIR="${APP_HOME}/models/mistral-7b-instruct"
MODEL_FILE="${MODEL_DIR}/ggml-model-Q4_K_M.gguf" # pick your quant
LLAMA_PORT=8080
# -----------------------------------

echo "[1/7] Apt packages"
sudo apt-get update -y
sudo apt-get install -y git build-essential cmake python3-venv python3-pip \
  libopenblas-dev pkg-config curl wget

echo "[2/7] Clone repos -> ${SRC_DIR}"
mkdir -p "${SRC_DIR}"
cd "${SRC_DIR}"
for url in "${REPOS[@]}"; do
  name=$(basename "$url" .git)
  if [ -d "$name/.git" ]; then
    echo "  - $name exists, pulling"
    (cd "$name" && git pull --ff-only)
  else
    echo "  - cloning $name"
    git clone "$url"
  fi
done

echo "[3/7] Python venv at ${PY_ENV}"
python3 -m venv "${PY_ENV}"
# shellcheck disable=SC1090
source "${PY_ENV}/bin/activate"
pip install --upgrade pip wheel

# Optional: try to install requirements if present
for r in "${SRC_DIR}"/*/requirements*.txt; do
  [ -f "$r" ] && echo "  - pip install -r $r" && pip install -r "$r" || true
done

echo "[4/7] Build llama.cpp"
if [ ! -d "${LLAMA_DIR}" ]; then
  git clone https://github.com/ggerganov/llama.cpp.git "${LLAMA_DIR}"
fi
cd "${LLAMA_DIR}"
git pull --ff-only || true
mkdir -p build && cd build
cmake -DGGML_BLAS=ON -DGGML_BLAS_VENDOR=OpenBLAS ..
make -j"$(nproc)"
cd ..

echo "[5/7] Hugging Face login / model fetch"
mkdir -p "${MODEL_DIR}"
if ! command -v huggingface-cli >/dev/null 2>&1; then
  pip install "huggingface_hub[cli]"
fi

if [ -z "${HF_TOKEN:-}" ]; then
  echo "NOTE: export HF_TOKEN=YOUR_TOKEN to enable model download."
else
  huggingface-cli login --token "$HF_TOKEN" --add-to-git-credential || true
  echo "Fetching model (you may need acceptance on HF): ${HF_MODEL}"
  huggingface-cli download "${HF_MODEL}" --include "*/Q4_K_M/*" --local-dir "${MODEL_DIR}" || true
fi

# Fallback: skip if no file present yet
if [ ! -f "${MODEL_FILE}" ]; then
  echo "WARN: ${MODEL_FILE} not found. Place a *.gguf in ${MODEL_DIR} and restart services later."
fi

echo "[6/7] Systemd units"
sudo tee /etc/systemd/system/llama-server.service >/dev/null <<EOF
[Unit]
Description=llama.cpp REST server
After=network.target

[Service]
User=${APP_USER}
Environment=LD_LIBRARY_PATH=${LLAMA_DIR}/build/bin
ExecStart=${LLAMA_DIR}/build/bin/llama-server --port ${LLAMA_PORT} \\
  --model ${MODEL_FILE} --n-gpu-layers 0 --ctx-size 4096 --embedding
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

echo "[7/7] Enable & start llama-server (if model exists)"
sudo systemctl daemon-reload
if [ -f "${MODEL_FILE}" ]; then
  sudo systemctl enable --now llama-server.service
  systemctl --no-pager --full status llama-server.service || true
else
  echo "Skipping start; model missing. Add a GGUF to ${MODEL_DIR} and run:"
  echo "  sudo systemctl restart llama-server.service"
fi

echo "Done. Activate env with: source ${PY_ENV}/bin/activate"

