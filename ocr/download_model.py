"""Install and verify the pinned MLX conversion of Baidu Unlimited-OCR."""
from hashlib import file_digest
from pathlib import Path
import sys

from huggingface_hub import snapshot_download

MODEL = "mlx-community/Unlimited-OCR-4bit"
REVISION = "945968c0fd6883390c2ef71f26a3e9955ad379c0"
WEIGHT_SHA256 = "3797dc317a14b09c4e0ae0c324df8641c92992d60b8dab8e6318273d57c9f203"
WEIGHT_BYTES = 2451215084
REQUIRED_FILES = (
    "config.json", "model.safetensors.index.json", "processor_config.json",
    "special_tokens_map.json", "tokenizer.json", "tokenizer_config.json", "chat_template.jinja",
)


def verify_weights(directory):
    weight = directory / "model.safetensors"
    if not weight.is_file() or weight.stat().st_size != WEIGHT_BYTES:
        return False
    with weight.open("rb") as source:
        return file_digest(source, "sha256").hexdigest() == WEIGHT_SHA256


def install(destination):
    marker = destination / ".tinycast-model-revision"
    metadata_ready = all((destination / name).is_file() for name in REQUIRED_FILES)
    if metadata_ready and verify_weights(destination):
        marker.write_text(REVISION + "\n", encoding="utf-8")
        return

    marker.unlink(missing_ok=True)
    snapshot_download(
        MODEL,
        revision=REVISION,
        local_dir=destination,
        allow_patterns=["*.json", "*.jinja", "*.safetensors", "README.md", "LICENSE*"],
    )
    if not verify_weights(destination):
        raise RuntimeError("The downloaded weights did not match the pinned SHA-256.")
    marker.write_text(REVISION + "\n", encoding="utf-8")


if __name__ == "__main__":
    install(Path(sys.argv[1]))
