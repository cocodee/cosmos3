#!/usr/bin/env python3
"""
PDF to Chinese Markdown converter using PyMuPDF + LLM translation.
"""

import fitz
import os
import time
import json
import urllib.request
from pathlib import Path

PDF_PATH = "/root/data1/kdi/workspace/cosmos3/cosmos3-technical-report.pdf"
OUTPUT_PATH = "/root/data1/kdi/workspace/cosmos3/cosmos3-technical-report-zh.md"

API_URL = os.environ.get("ANTHROPIC_BASE_URL", "").rstrip("/") + "/v1/messages"
API_KEY = os.environ.get("ANTHROPIC_API_KEY", "") or os.environ.get("ANTHROPIC_AUTH_TOKEN", "")
MODEL = os.environ.get("ANTHROPIC_MODEL", "MiniMax-M2.7")
MAX_TOKENS = 4096


def translate_openai_style(text, title, api_url, api_key, model):
    """Translate via OpenAI-compatible API that supports anthropic-version header."""
    if not text.strip():
        return ""
    if not api_key:
        return f"[翻译跳过 - 无API密钥]\n{text}"

    headers = {
        "Content-Type": "application/json",
        "x-api-key": api_key,
        "anthropic-version": "2023-06-01",
        "anthropic-dangerous-direct-browser-access": "true"
    }

    prompt = f"""你是一位专业技术翻译家。将以下英文文本翻译成中文。
规则：
- 保留所有markdown格式（标题###、列表-、**粗体**、代码块```等）
- 保留章节标题
- 保留公式和LaTeX格式
- 使用专业正式的中文，适合技术报告
- 保留英文专有名词并在首次出现时附中文翻译

要翻译的英文文本：
{text[:6000]}"""

    payload = {
        "model": model,
        "max_tokens": MAX_TOKENS,
        "messages": [{"role": "user", "content": prompt}]
    }

    try:
        req = urllib.request.Request(
            api_url,
            data=json.dumps(payload).encode("utf-8"),
            headers=headers,
            method="POST"
        )
        with urllib.request.urlopen(req, timeout=120) as resp:
            result = json.loads(resp.read().decode("utf-8"))
            content = result.get("content", [])
            for block in content:
                if isinstance(block, dict) and block.get("type") == "text":
                    return block["text"]
                elif isinstance(block, dict) and block.get("type") == "thinking":
                    continue  # skip
            return str(content)
    except Exception as e:
        return f"[翻译错误: {e}]\n{text}"


def main():
    print(f"Opening: {PDF_PATH}")
    doc = fitz.open(PDF_PATH)
    print(f"Pages: {len(doc)}, TOC entries: {len(doc.get_toc())}")

    # Extract chapters from TOC
    toc = doc.get_toc()
    chapters = []
    for entry in toc:
        level, title, page = entry[0], entry[1], entry[2]
        chapters.append({"level": level, "title": title, "page": page, "content": ""})

    # Determine page ranges and collect content
    total_pages = len(doc)
    for i, ch in enumerate(chapters):
        start = ch["page"] - 1  # 0-indexed
        end = chapters[i + 1]["page"] - 1 if i + 1 < len(chapters) else total_pages - 1
        ch["start"] = start
        ch["end"] = end
        texts = []
        for p in range(start, min(end + 1, total_pages)):
            texts.append(doc[p].get_text("text"))
        ch["content"] = "\n".join(texts)

    print(f"\nExtracted {len(chapters)} chapters")
    for ch in chapters[:5]:
        print(f"  [{ch['level']}] {ch['title'][:40]} | {len(ch['content'])} chars")

    # Translate each chapter
    if not API_KEY:
        print("\nNo API key - writing English with Chinese section markers")
    else:
        print(f"\nTranslating with {MODEL}...")

    for i, ch in enumerate(chapters):
        print(f"  [{i+1}/{len(chapters)}] {ch['title'][:40]}... ", end="", flush=True)
        if API_KEY and ch["content"].strip():
            translated = translate_openai_style(ch["content"], ch["title"], API_URL, API_KEY, MODEL)
            ch["translated"] = translated
        else:
            ch["translated"] = ch["content"]
        print(f"({len(ch['translated'])} chars)")
        time.sleep(0.3)

    # Build markdown
    lines = []
    lines.append("# Cosmos 3: 全模态物理AI世界模型\n")
    lines.append("> 原文: NVIDIA Cosmos 3 Technical Report\n\n")
    lines.append("---\n\n")

    for ch in chapters:
        lines.append(f"{'#' * ch['level']} {ch['title']}\n\n")
        if ch.get("translated"):
            lines.append(ch["translated"].strip() + "\n\n")

    md = "".join(lines)
    Path(OUTPUT_PATH).write_text(md, encoding="utf-8")
    print(f"\nSaved: {OUTPUT_PATH} ({len(md)} chars)")

    doc.close()


if __name__ == "__main__":
    main()