#!/usr/bin/env bash
set -euo pipefail

MODEL_DIR="${MODEL_DIR:-/opt/models/mistral-7b-instruct}"
HF_MODEL="${HF_MODEL:-mistralai/Mistral-7B-Instruct-v0.2}"
PATTERN="${PATTERN:-*Q4_K_M*}"   # adjust if you prefer a different quant

python3 -m pip install --upgrade "huggingface_hub[cli]" >/dev/null 2>&1 || true

if [ -z "${HF_TOKEN:-}" ]; then
  echo "Export your token first:  export HF_TOKEN=..."; exit 1
fi

mkdir -p "${MODEL_DIR}"
huggingface-cli login --token "$HF_TOKEN" --add-to-git-credential || true
echo "Downloading ${HF_MODEL} -> ${MODEL_DIR} (pattern: ${PATTERN})"
huggingface-cli download "${HF_MODEL}" --include "${PATTERN}" --local-dir "${MODEL_DIR}"
echo "Done. Restart server:  sudo systemctl restart llama-server.service"
