from __future__ import annotations

import argparse
import json
import signal
import sys
from pathlib import Path

from . import __version__
from .events import Reporter
from .models import ROOT, SUPPORTED_VOICES, ensure_models, voice_catalog


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="epub-to-m4b",
        description="Inspect and convert DRM-free EPUBs and plain-text files to M4B audiobooks.",
    )
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    commands = parser.add_subparsers(dest="command", required=True)

    inspect = commands.add_parser("inspect", help="Extract EPUB or plain text and show the chapter summary.")
    inspect.add_argument("epub", type=Path)
    inspect.add_argument("--json", action="store_true", help="Write one structured inspection event including extracted text.")

    preview = commands.add_parser("preview", help="Generate a short voice preview using text from the source.")
    preview.add_argument("epub", type=Path)
    preview.add_argument("--chapter", type=int, default=1, help="1-based extracted chapter number (default: 1).")
    preview.add_argument("--voice", choices=SUPPORTED_VOICES, default="af_heart")
    preview.add_argument("--speed", type=float, default=1.0)
    preview.add_argument("--output", type=Path)
    preview.add_argument("--json-progress", action="store_true")

    convert = commands.add_parser("convert", help="Create an AAC M4B with verified chapter markers.")
    convert.add_argument("epub", type=Path)
    convert.add_argument("--output", type=Path)
    convert.add_argument("--voice", choices=SUPPORTED_VOICES, default="af_heart")
    convert.add_argument("--speed", type=float, default=1.0)
    convert.add_argument("--fallback-cover", type=Path, help="Embed this PNG only when the source has no cover.")
    convert.add_argument("--ignore-section", type=int, action="append", default=[], help="Exclude a 1-based section from narration; may be repeated.")
    convert.add_argument("--yes", action="store_true", help="Confirm generation after reviewing an inspection summary.")
    convert.add_argument("--overwrite", action="store_true", help="Replace the selected output only after successful verification.")
    convert.add_argument("--json-progress", action="store_true", help="Emit structured JSONL progress events on stdout.")

    models = commands.add_parser("models", help="Download once and verify the full-precision Kokoro model and voices.")
    models.add_argument("action", choices=("download",))
    models.add_argument("--json-progress", action="store_true")

    voices = commands.add_parser("voices", help="List the supported English voices in the downloaded model.")
    voices.add_argument("--json-progress", action="store_true")
    commands.add_parser("capabilities", help="Report supported voice and language choices as JSON.")
    return parser


def _print_summary(book, inspection_path: Path | None = None) -> None:
    print(f"Title: {book.title}")
    print(f"Author: {book.author}")
    print(f"Language: {book.language}")
    print(f"Reading order: {len(book.chapters)} text sections; {book.character_count:,} visible characters")
    print("Chapters:")
    for chapter in book.chapters:
        print(f"  {chapter.index:>3}. {chapter.title} [{chapter.char_count:,} chars; name from {chapter.title_source}]")
    if book.excluded:
        print("\nExcluded spine items (not narrated):")
        for item in book.excluded:
            print(f"  - {item}")
    if book.warnings:
        print("\nReview warnings:")
        for warning in book.warnings:
            print(f"  - {warning}")
    if inspection_path:
        print(f"\nFull extracted reading-order text: {inspection_path}")


def _inspection_path(book) -> Path:
    return ROOT / "jobs" / "inspections" / f"{book.sha256[:20]}.txt"


def _command_inspect(args) -> int:
    from .epub_reader import write_inspection_text
    from .text_reader import inspect_source

    book = inspect_source(args.epub)
    if args.json:
        print(json.dumps({"event": "inspection", **book.json_value(include_text=True)}, ensure_ascii=False), flush=True)
        return 0
    report_path = _inspection_path(book)
    write_inspection_text(book, report_path)
    _print_summary(book, report_path)
    return 0


def _command_preview(args) -> int:
    from .pipeline import make_preview
    from .text_reader import inspect_source

    book = inspect_source(args.epub)
    reporter = Reporter(args.json_progress)
    output = args.output or (ROOT / "jobs" / "previews" / f"{book.sha256[:16]}-chapter-{args.chapter:03d}-{args.voice}-{args.speed:g}.wav")
    result = make_preview(book, args.chapter, args.voice, args.speed, output.expanduser().resolve(), reporter)
    if not args.json_progress:
        print(f"Voice: {result['voice']} at {result['speed']:g}x")
        print(f"Preview chapter: {result['chapter_title']}")
        print(f"Text from the source ({result['character_count']} characters):")
        print(result["text"])
        print(f"\nPreview audio: {result['path']} ({result['duration_seconds']:.1f}s)")
    return 0


def _command_convert(args) -> int:
    from .pipeline import convert_book, default_output
    from .text_reader import inspect_source

    book = inspect_source(args.epub)
    ignored = set(args.ignore_section)
    available = {chapter.index for chapter in book.chapters}
    if not ignored <= available:
        raise ValueError("An ignored section number is not present in this book.")
    if ignored == available:
        raise ValueError("At least one section must be included.")
    if ignored:
        book.chapters = [chapter for chapter in book.chapters if chapter.index not in ignored]
    if book.cover is None and args.fallback_cover:
        content = args.fallback_cover.expanduser().read_bytes()
        if not content.startswith(b"\x89PNG\r\n\x1a\n"):
            raise ValueError("The fallback cover must be a PNG image.")
        book.cover = ("image/png", content)
    destination = args.output.expanduser().resolve() if args.output else default_output(book).resolve()
    if destination.exists() and not args.overwrite:
        raise FileExistsError(f"Output already exists and was left untouched: {destination}.")
    if not args.yes:
        if args.json_progress:
            raise ValueError("JSON progress mode requires --yes; review the output of 'inspect' first.")
        _print_summary(book)
        response = input(f"\nType YES to narrate this extracted text and create {destination}: ")
        if response.strip() != "YES":
            print("Conversion cancelled; no audio was generated.")
            return 0
    reporter = Reporter(args.json_progress)
    if not args.json_progress:
        print(f"Output: {destination}")
        print(f"Voice: {args.voice} at {args.speed:g}x")
    result = convert_book(book, destination, args.voice, args.speed, args.overwrite, reporter, ignored_sections=sorted(ignored))
    if not args.json_progress:
        print(f"\nVerified audiobook: {result['path']}")
        print(f"Recovery manifest: {result['manifest']}")
    return 0


def _command_models(args) -> int:
    reporter = Reporter(args.json_progress)
    engine, record = ensure_models(reporter)
    if not args.json_progress:
        model = record["files"]["kokoro-v1_0-mlx.safetensors"]
        voices = record["files"]["voices-v1.0.bin"]
        print(f"Verified {engine.version} full-precision model ({model['bytes']:,} bytes, SHA-256 {model['sha256']})")
        print(f"Verified voice data ({voices['bytes']:,} bytes, SHA-256 {voices['sha256']})")
        print(f"English voices: {', '.join(SUPPORTED_VOICES)}")
    else:
        reporter.emit("models_ready", model=record)
    return 0


def _command_voices(args) -> int:
    reporter = Reporter(args.json_progress)
    engine, _ = ensure_models(reporter)
    result = [voice for voice in SUPPORTED_VOICES if voice in engine.voices()]
    if args.json_progress:
        reporter.emit("voices", voices=result)
    else:
        for voice in result:
            print(voice)
    return 0


def main(argv: list[str] | None = None) -> int:
    signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
    args = _parser().parse_args(argv)
    try:
        if args.command == "inspect":
            return _command_inspect(args)
        if args.command == "preview":
            return _command_preview(args)
        if args.command == "convert":
            return _command_convert(args)
        if args.command == "models":
            return _command_models(args)
        if args.command == "voices":
            return _command_voices(args)
        if args.command == "capabilities":
            print(json.dumps({"event": "capabilities", "languages": ["en"], "voices": voice_catalog()}), flush=True)
            return 0
        return 2
    except KeyboardInterrupt:
        print("\nCancelled. Completed verified audio chunks remain available for resume.", file=sys.stderr)
        return 130
    except Exception as error:
        json_mode = getattr(args, "json_progress", False) or getattr(args, "json", False)
        Reporter(json_mode).error(str(error))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
