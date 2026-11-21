from __future__ import annotations

import hashlib
import base64
import posixpath
import re
import zipfile
from dataclasses import dataclass
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

import ebooklib
from ebooklib import epub


BLOCK_TAGS = {
    "address", "article", "blockquote", "br", "caption", "dd", "div", "dl", "dt",
    "figcaption", "figure", "footer", "h1", "h2", "h3", "h4", "h5", "h6",
    "header", "hr", "li", "main", "ol", "p", "pre", "section", "table", "tbody",
    "td", "tfoot", "th", "thead", "tr", "ul",
}
VOID_TAGS = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}
SKIP_TAGS = {"head", "script", "style", "noscript", "nav", "svg", "math"}


@dataclass
class TextSegment:
    kind: str
    text: str
    anchor_ids: list[str]


@dataclass
class Chapter:
    index: int
    item_id: str
    href: str
    title: str
    title_source: str
    text: str
    segments: list[TextSegment]
    char_count: int

    def json_value(self) -> dict:
        return {
            "index": self.index,
            "item_id": self.item_id,
            "href": self.href,
            "title": self.title,
            "title_source": self.title_source,
            "text": self.text,
            "char_count": self.char_count,
        }


@dataclass
class Book:
    path: Path
    sha256: str
    title: str
    author: str
    language: str
    chapters: list[Chapter]
    warnings: list[str]
    excluded: list[str]
    cover: tuple[str, bytes] | None

    @property
    def full_text(self) -> str:
        return "\n\n".join(chapter.text for chapter in self.chapters if chapter.text)

    @property
    def character_count(self) -> int:
        return sum(chapter.char_count for chapter in self.chapters)

    def json_value(self, include_text: bool = True) -> dict:
        return {
            "path": str(self.path),
            "sha256": self.sha256,
            "title": self.title,
            "author": self.author,
            "language": self.language,
            "chapter_count": len(self.chapters),
            "character_count": self.character_count,
            "warnings": self.warnings,
            "excluded": self.excluded,
            "cover_base64": base64.b64encode(self.cover[1]).decode("ascii") if self.cover else None,
            "cover_media_type": self.cover[0] if self.cover else None,
            "chapters": [chapter.json_value() if include_text else {
                "index": chapter.index,
                "title": chapter.title,
                "title_source": chapter.title_source,
                "char_count": chapter.char_count,
                "href": chapter.href,
            } for chapter in self.chapters],
        }


class VisibleTextParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.segments: list[TextSegment] = []
        self.current: list[str] = []
        self.current_kind = "paragraph"
        self.heading_depth = 0
        self.skip_stack: list[str] = []
        self.document_title: list[str] = []
        self.in_title = False
        self.pending_anchor_ids: list[str] = []

    def _flush(self) -> None:
        value = re.sub(r"\s+", " ", "".join(self.current)).strip()
        if value:
            self.segments.append(TextSegment(self.current_kind, value, self.pending_anchor_ids))
            self.pending_anchor_ids = []
        self.current = []
        self.current_kind = "heading" if self.heading_depth else "paragraph"

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attrs_map = {key.lower(): (value or "") for key, value in attrs}
        if self.skip_stack:
            if tag == "title" and "head" in self.skip_stack:
                self.skip_stack.append(tag)
                self.in_title = True
                return
            if tag not in VOID_TAGS:
                self.skip_stack.append(tag)
            return
        hidden = "hidden" in attrs_map or attrs_map.get("aria-hidden", "").lower() == "true"
        hidden = hidden or "display:none" in attrs_map.get("style", "").replace(" ", "").lower()
        if tag in SKIP_TAGS or hidden:
            self._flush()
            if tag not in VOID_TAGS:
                self.skip_stack.append(tag)
            return
        if tag == "title":
            self.in_title = True
        if tag in BLOCK_TAGS:
            self._flush()
            if tag.startswith("h") and len(tag) == 2 and tag[1].isdigit():
                self.heading_depth += 1
                self.current_kind = "heading"
        anchor = attrs_map.get("id") or attrs_map.get("name")
        if anchor:
            self._flush()
            if anchor not in self.pending_anchor_ids:
                self.pending_anchor_ids.append(anchor)
        if tag == "img" and attrs_map.get("alt", "").strip():
            self._flush()
            self.segments.append(TextSegment("paragraph", attrs_map["alt"].strip(), self.pending_anchor_ids))
            self.pending_anchor_ids = []

    def handle_startendtag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        self.handle_starttag(tag, attrs)
        self.handle_endtag(tag)

    def handle_endtag(self, tag: str) -> None:
        if self.skip_stack:
            for index in range(len(self.skip_stack) - 1, -1, -1):
                if self.skip_stack[index] == tag:
                    del self.skip_stack[index:]
                    break
            if tag == "title":
                self.in_title = False
            return
        if tag == "title":
            self.in_title = False
        if tag in BLOCK_TAGS:
            self._flush()
            if tag.startswith("h") and len(tag) == 2 and tag[1].isdigit():
                self.heading_depth = max(0, self.heading_depth - 1)
                self.current_kind = "heading" if self.heading_depth else "paragraph"

    def handle_data(self, data: str) -> None:
        if self.skip_stack:
            if self.in_title:
                self.document_title.append(data)
            return
        if self.in_title:
            self.document_title.append(data)
        if data.strip():
            if self.current and not self.current[-1].endswith((" ", "\n")):
                self.current.append(" ")
            self.current.append(data)

    def result(self) -> tuple[list[TextSegment], str]:
        self._flush()
        title = re.sub(r"\s+", " ", "".join(self.document_title)).strip()
        return self.segments, title


def _first_metadata(book, key: str, fallback: str = "") -> str:
    values = book.get_metadata("DC", key)
    if not values:
        return fallback
    text = values[0][0]
    return str(text).strip() if text else fallback


def _flatten_toc(nodes) -> list[tuple[str, str]]:
    links: list[tuple[str, str]] = []
    if isinstance(nodes, (list, tuple)):
        for node in nodes:
            links.extend(_flatten_toc(node))
        return links
    href = getattr(nodes, "href", None)
    title = getattr(nodes, "title", None)
    if href and title:
        links.append((str(href), str(title).strip()))
    children = getattr(nodes, "children", None)
    if children:
        links.extend(_flatten_toc(children))
    return links


def _target_path(value: str) -> str:
    path = unquote(urlsplit(value).path)
    normalized = posixpath.normpath(path).lstrip("./")
    return normalized


def _href_matches(toc_href: str, item_href: str) -> bool:
    left = _target_path(toc_href)
    right = _target_path(item_href)
    return bool(left and right and (left == right or left.endswith("/" + right) or right.endswith("/" + left)))


def _cover(book) -> tuple[str, bytes] | None:
    candidate = None
    for _, attrs in book.get_metadata("OPF", "cover"):
        content_id = attrs.get("content")
        if content_id:
            candidate = book.get_item_with_id(content_id)
            if candidate:
                break
    if candidate is None:
        items = list(book.get_items_of_type(ebooklib.ITEM_COVER))
        candidate = items[0] if items else None
    if candidate is None:
        for item in book.get_items_of_type(ebooklib.ITEM_IMAGE):
            if "cover" in (item.get_name() or "").lower():
                candidate = item
                break
    if candidate is None:
        return None
    media_type = getattr(candidate, "media_type", "") or "application/octet-stream"
    if not media_type.startswith("image/"):
        return None
    return media_type, candidate.get_content()


def _reject_non_font_encryption(path: Path) -> None:
    try:
        with zipfile.ZipFile(path) as archive:
            if "META-INF/encryption.xml" not in archive.namelist():
                return
            content = archive.read("META-INF/encryption.xml").decode("utf-8", "replace")
            algorithms = re.findall(r"Algorithm\s*=\s*['\"]([^'\"]+)", content, flags=re.IGNORECASE)
            font_obfuscation = {
                "http://www.idpf.org/2008/embedding",
                "http://ns.adobe.com/pdf/enc#RC",
            }
            unsupported = [algorithm for algorithm in algorithms if algorithm not in font_obfuscation]
            if unsupported:
                raise ValueError("This EPUB contains encrypted content and may use DRM; DRM-protected EPUBs are not supported.")
    except zipfile.BadZipFile as error:
        raise ValueError("The input is not a valid EPUB ZIP archive.") from error


def inspect_epub(path: str | Path) -> Book:
    epub_path = Path(path).expanduser().resolve()
    if not epub_path.is_file():
        raise FileNotFoundError(f"EPUB file not found: {epub_path}")
    if epub_path.suffix.lower() != ".epub":
        raise ValueError("Choose a file with the .epub extension.")
    _reject_non_font_encryption(epub_path)
    digest_context = hashlib.sha256()
    with epub_path.open("rb") as source_file:
        for block in iter(lambda: source_file.read(1024 * 1024), b""):
            digest_context.update(block)
    digest = digest_context.hexdigest()
    try:
        source = epub.read_epub(str(epub_path), options={"raise_exceptions": True})
    except Exception as error:
        raise ValueError(f"Could not read this EPUB: {error}") from error

    toc = _flatten_toc(source.toc)
    warnings: list[str] = []
    excluded: list[str] = []
    chapters: list[Chapter] = []
    for spine_index, spine_entry in enumerate(source.spine, start=1):
        item_id = spine_entry[0] if isinstance(spine_entry, (list, tuple)) else spine_entry
        linear = spine_entry[1] if isinstance(spine_entry, (list, tuple)) and len(spine_entry) > 1 else "yes"
        item = source.get_item_with_id(item_id)
        if item is None:
            excluded.append(f"Spine item {item_id!r} (position {spine_index}): item id was not found.")
            continue
        href = item.get_name() or str(item_id)
        if item.get_type() == ebooklib.ITEM_NAVIGATION:
            excluded.append(f"Spine item {href}: navigation document excluded from narration.")
            continue
        if str(item_id).lower() in {"nav", "navigation", "toc"} or Path(href).stem.lower() in {"nav", "navigation", "toc"}:
            excluded.append(f"Spine item {href}: navigation document excluded from narration.")
            continue
        if item.get_type() != ebooklib.ITEM_DOCUMENT:
            excluded.append(f"Spine item {href}: non-document media item excluded from narration.")
            continue
        parser = VisibleTextParser()
        try:
            parser.feed(item.get_content().decode("utf-8", "replace"))
            parser.close()
        except Exception as error:
            warnings.append(f"Could not fully parse {href}: {error}")
        segments, document_title = parser.result()
        text = "\n".join(segment.text for segment in segments)
        if not text:
            warnings.append(f"Spine document {href} contains no visible text and will be skipped.")
            continue

        if linear == "no":
            warnings.append(f"Included non-linear spine item {href} in its declared reading-order position; review whether it should be narrated.")
        toc_candidates = [(target, title) for target, title in toc if _href_matches(target, href)]
        mapped = _split_at_toc_anchors(segments, toc_candidates)
        if mapped is not None:
            sections = mapped
            if len(sections) > 1:
                warnings.append(f"Split {href} at {len(sections) - 1} table-of-contents anchor(s), preserving all spine text.")
            if sections and sections[0][2] == "generated fallback":
                warnings.append(f"The table of contents does not name the opening text in {href}; that text is included under a generated section name.")
            for section_segments, title, title_source in sections:
                chapter_text = "\n".join(segment.text for segment in section_segments)
                if not chapter_text:
                    continue
                chapters.append(Chapter(
                    index=len(chapters) + 1,
                    item_id=str(item_id),
                    href=href,
                    title=title.strip() or f"Section {len(chapters) + 1}",
                    title_source=title_source,
                    text=chapter_text,
                    segments=section_segments,
                    char_count=len(chapter_text),
                ))
            continue

        heading = _opening_heading(segments)
        title = heading or f"Section {len(chapters) + 1}"
        title_source = "section heading" if heading else "generated fallback"
        unique_titles = list(dict.fromkeys(title for _, title in toc_candidates))
        if len(unique_titles) == 1 and len(toc_candidates) == 1:
            title, title_source = unique_titles[0], "table of contents"
        elif len(toc_candidates) > 1:
            warnings.append(f"The table-of-contents entries for {href} did not map cleanly to text anchors; using its {title_source} as the chapter name.")
        else:
            warnings.append(f"No direct table-of-contents chapter mapped to {href}; using its {title_source} as the chapter name.")
        chapters.append(Chapter(
            index=len(chapters) + 1,
            item_id=str(item_id),
            href=href,
            title=title.strip() or f"Section {len(chapters) + 1}",
            title_source=title_source,
            text=text,
            segments=segments,
            char_count=len(text),
        ))

    if not chapters:
        raise ValueError("No readable text was found in the EPUB spine. It may be image-only, malformed, or DRM-protected.")

    title = _first_metadata(source, "title", epub_path.stem)
    authors = [str(value[0]).strip() for value in source.get_metadata("DC", "creator") if value and value[0]]
    author = ", ".join(authors) if authors else "Unknown author"
    language = _first_metadata(source, "language", "en")
    return Book(
        path=epub_path,
        sha256=digest,
        title=title,
        author=author,
        language=language,
        chapters=chapters,
        warnings=warnings,
        excluded=excluded,
        cover=_cover(source),
    )


def write_inspection_text(book: Book, destination: Path) -> None:
    lines = [f"Title: {book.title}", f"Author: {book.author}", f"Source: {book.path}", f"SHA-256: {book.sha256}", ""]
    for chapter in book.chapters:
        lines.extend([f"===== Chapter {chapter.index}: {chapter.title} ({chapter.title_source}) =====", chapter.text, ""])
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text("\n".join(lines), encoding="utf-8")


def _split_at_toc_anchors(segments: list[TextSegment], candidates: list[tuple[str, str]]) -> list[tuple[list[TextSegment], str, str]] | None:
    """Use a multi-entry TOC only when each unique fragment maps to extracted text."""
    if not candidates:
        return None
    parsed = [(urlsplit(href).fragment, title) for href, title in candidates]
    if len(candidates) == 1 and not parsed[0][0]:
        return [(segments, parsed[0][1], "table of contents")]
    if not all(fragment for fragment, _ in parsed):
        return None
    fragments = [unquote(fragment) for fragment, _ in parsed]
    if len(set(fragments)) != len(fragments):
        return None
    positions: list[tuple[int, str, str]] = []
    for fragment, title in parsed:
        target = unquote(fragment)
        position = next((index for index, segment in enumerate(segments) if target in segment.anchor_ids), None)
        if position is None:
            return None
        positions.append((position, title, target))
    positions.sort(key=lambda value: value[0])
    if len({position for position, _, _ in positions}) != len(positions):
        return None

    sections: list[tuple[list[TextSegment], str, str]] = []
    first_position = positions[0][0]
    if first_position > 0:
        preamble = segments[:first_position]
        first_heading = _opening_heading(preamble)
        sections.append((preamble, first_heading or "Unlisted section", "section heading" if first_heading else "generated fallback"))
    for index, (start, title, _) in enumerate(positions):
        end = positions[index + 1][0] if index + 1 < len(positions) else len(segments)
        section = segments[start:end]
        if section:
            sections.append((section, title, "table of contents"))
    return sections if sections else None


def _opening_heading(segments: list[TextSegment], lookahead: int = 800) -> str:
    consumed = 0
    for segment in segments:
        if segment.kind == "heading" and consumed <= lookahead:
            return segment.text
        consumed += len(segment.text) + 1
    return ""
