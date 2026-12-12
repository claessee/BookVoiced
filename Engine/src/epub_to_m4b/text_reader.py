from __future__ import annotations

import hashlib
import re
from pathlib import Path

from .epub_reader import Book, Chapter, TextSegment, inspect_epub


def inspect_source(path: str | Path) -> Book:
    source = Path(path).expanduser().resolve()
    if source.suffix.lower() == ".txt":
        return inspect_text(source)
    return inspect_epub(source)


def inspect_text(path: str | Path) -> Book:
    source = Path(path).expanduser().resolve()
    if source.suffix.lower() != ".txt":
        raise ValueError("Choose a plain-text .txt file.")
    raw = source.read_bytes()
    encoding = "utf-16" if raw.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig"
    try:
        text = raw.decode(encoding)
    except UnicodeError as error:
        raise ValueError("The text file could not be decoded. Save it as UTF-8 or UTF-16 with a byte-order mark.") from error
    # Reject C0 controls except tab, LF, form feed and CR in one native scan.
    if re.search(r"[\x00-\x08\x0b\x0e-\x1f]", text):
        raise ValueError("This file contains binary data. Choose a plain-text .txt file.")
    text = text.replace("\r\n", "\n").replace("\r", "\n").strip()
    if not text:
        raise ValueError("The text file is empty. Add text before creating an audiobook.")
    title = re.sub(r"\s+", " ", source.stem).strip() or "Untitled text"
    segments = [TextSegment("paragraph", paragraph.strip(), [])
                for paragraph in re.split(r"\n[ \t]*\n", text) if paragraph.strip()]
    chapter = Chapter(1, "text", source.name, title, "filename", text, segments, len(text))
    return Book(path=source, sha256=hashlib.sha256(raw).hexdigest(), title=title,
                author="", language="en", chapters=[chapter], warnings=[], excluded=[], cover=None)
