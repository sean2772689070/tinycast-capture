"""Run the local Baidu model once and return recognized blocks to AppKit."""
import argparse
from contextlib import redirect_stdout
import json
from io import BytesIO
from pathlib import Path
import re
import sys

TAG = re.compile(r"<\|det\|>(.*?)<\|/det\|>", re.DOTALL)
BOX = re.compile(r"\[\s*(\d{1,4})\s*,\s*(\d{1,4})\s*,\s*(\d{1,4})\s*,\s*(\d{1,4})\s*\]")
PROTOCOL_MARKUP = re.compile(r"<\|[^|<>]+\|>|</?PAGE>", re.IGNORECASE)
TABLE_MARKUP = re.compile(r"<(/?)(table|thead|tbody|tr|td|th|br)(?:\s[^<>]*)?/?>", re.IGNORECASE)
MAX_TOKENS = 1536
MAX_IMAGE_EDGE = 2560
DOCUMENT_PROMPT = "<image>document parsing."


def display_text(value):
    def table_separator(match):
        closing, tag = match.groups()
        if tag.lower() == "br" or (closing and tag.lower() == "tr"):
            return "\n"
        if closing and tag.lower() in ("td", "th"):
            return "\t"
        return ""

    cleaned = TABLE_MARKUP.sub(table_separator, PROTOCOL_MARKUP.sub("", value))
    return cleaned.strip()


def bounds(tag):
    items = []
    for match in BOX.finditer(tag):
        x1, y1, x2, y2 = map(int, match.groups())
        if 0 <= x1 < x2 <= 1000 and 0 <= y1 < y2 <= 1000:
            items.append([x1 / 1000, y1 / 1000, x2 / 1000, y2 / 1000])
    if not items:
        return None
    return [
        min(item[0] for item in items),
        min(item[1] for item in items),
        max(item[2] for item in items),
        max(item[3] for item in items),
    ]


def parse_blocks(output):
    matches = list(TAG.finditer(output))
    offsets = [(0, matches[0].start() if matches else len(output), None)]
    offsets.extend(
        (tag.end(), matches[i + 1].start() if i + 1 < len(matches) else len(output), bounds(tag[1]))
        for i, tag in enumerate(matches)
    )
    return [
        {"text": text, "box": box}
        for start, end, box in offsets
        if (text := display_text(output[start:end]))
    ]


def recognize(model_path, image):
    if not (model_path / ".tinycast-model-revision").is_file():
        raise RuntimeError("Unlimited-OCR 模型尚未安装，请运行 ocr/install.sh。")

    from mlx_vlm import generate, load

    model, processor = load(str(model_path), trust_remote_code=False)
    # Match the checkpoint's raw prompt, including the image token and no trailing space.
    result = generate(
        model,
        processor,
        DOCUMENT_PROMPT,
        image=[image],
        max_tokens=MAX_TOKENS,
        temperature=0.0,
        verbose=False,
        cropping=True,
        base_size=1024,
        image_size=640,
    )
    return {"blocks": parse_blocks(result.text), "truncated": result.generation_tokens >= MAX_TOKENS}


def main():
    argv = argparse.ArgumentParser()
    argv.add_argument("--model", type=Path, required=True)
    argv.add_argument("--image", type=Path, help="Optional test image. Defaults to PNG on stdin.")
    args = argv.parse_args()
    try:
        from PIL import Image

        with redirect_stdout(sys.stderr):
            source = args.image if args.image is not None else BytesIO(sys.stdin.buffer.read())
            with Image.open(source) as encoded:
                encoded.thumbnail((MAX_IMAGE_EDGE, MAX_IMAGE_EDGE), Image.Resampling.LANCZOS)
                image = encoded.convert("RGB")
            response = recognize(args.model, image)
    except Exception as exc:
        print(f"{type(exc).__name__}: {exc}", file=sys.stderr)
        response = {"error": str(exc)[:400]}
    print(json.dumps(response, ensure_ascii=False))


if __name__ == "__main__":
    main()
