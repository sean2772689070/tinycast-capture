#!/bin/bash
set -euo pipefail

cd -- "$(dirname -- "$0")"
if [[ "$(uname -sm)" != 'Darwin arm64' ]]; then
    printf '%s\n' 'Unlimited-OCR MLX 需要 Apple Silicon Mac。' >&2
    exit 1
fi
command -v uv >/dev/null || { printf '%s\n' '请安装 uv 后重新运行此脚本。' >&2; exit 1; }

runtime="$HOME/Library/Application Support/TinyCast Capture/OCR"
export UV_PROJECT_ENVIRONMENT="$runtime/venv"
export HF_HUB_DISABLE_TELEMETRY=1
export HF_HUB_DISABLE_XET="${HF_HUB_DISABLE_XET:-1}"
mkdir -p "$runtime"
uv sync --locked --no-dev --no-install-project
"$runtime/venv/bin/python" -I download_model.py "$runtime/model"
