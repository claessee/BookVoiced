from __future__ import annotations

import hashlib
import json
import uuid
from pathlib import Path

from epub_to_m4b.epub_reader import inspect_epub
from epub_to_m4b.events import Reporter
from epub_to_m4b import pipeline


ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests" / "fixtures" / "two-chapter.epub"
OUTPUT = ROOT / "build" / f"two-chapter-resume-{uuid.uuid4().hex[:8]}.m4b"
EXPECTED = [
    "First Chapter",
    "First Chapter\nFirst chapter begins with the alpha passage.\nThe second paragraph ends the opening chapter.",
    "Second Chapter",
    "Second Chapter\nSecond chapter starts after the first chapter has ended.\nThe final passage closes the fixture book.",
]


# A fresh job directory makes the interruption check repeatable even when the
# user's original completed fixture conversion already has cached chunks.
pipeline.ROOT = ROOT / "build" / f"resume-check-{uuid.uuid4().hex[:8]}"
book = inspect_epub(FIXTURE)
assert [chapter.title for chapter in book.chapters] == ["First Chapter", "Second Chapter"], [chapter.title for chapter in book.chapters]
assert [chapter.text for chapter in book.chapters] == [EXPECTED[1], EXPECTED[3]], [chapter.text for chapter in book.chapters]

actual_ensure_models = pipeline.ensure_models


def interrupt_after_one_generated_chunk(reporter):
    engine, manifest = actual_ensure_models(reporter)
    original_synthesize = engine.synthesize
    calls = 0

    def interrupted_synthesize(text, voice, speed):
        nonlocal calls
        calls += 1
        if calls == 2:
            raise KeyboardInterrupt
        return original_synthesize(text, voice, speed)

    engine.synthesize = interrupted_synthesize
    return engine, manifest


pipeline.ensure_models = interrupt_after_one_generated_chunk
try:
    pipeline.convert_book(book, OUTPUT, "af_heart", 1.0, False, Reporter())
    raise AssertionError("The forced interruption did not happen.")
except KeyboardInterrupt:
    pass
finally:
    pipeline.ensure_models = actual_ensure_models

assert not OUTPUT.exists(), "An interrupted conversion left a completed-looking M4B behind."
book_jobs = pipeline.ROOT / "jobs" / book.sha256[:16]
manifests = list(book_jobs.glob("*/manifest.json"))
assert len(manifests) == 1, f"Expected one resumable job manifest, got {manifests}."
manifest_path = manifests[0]
partial_manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
assert partial_manifest["state"] == "interrupted"
assert len(partial_manifest["chunks"]) == 1, partial_manifest["chunks"]

result = pipeline.convert_book(book, OUTPUT, "af_heart", 1.0, False, Reporter())
assert OUTPUT.is_file()
completed = json.loads(Path(result["manifest"]).read_text(encoding="utf-8"))
assert completed["state"] == "verified"
assert len(completed["chunks"]) == 2
assert len(completed["chapter_timing"]) == 2
assert completed["chapter_timing"][0]["start_frames"] == 0
assert completed["chapter_timing"][0]["end_frames"] == completed["chapter_timing"][1]["start_frames"]
assert completed["chapter_timing"][1]["end_frames"] == sum(value["frames"] for value in completed["chunks"].values())
assert result["probe"]["chapters"][0]["tags"]["title"] == "First Chapter"
assert result["probe"]["chapters"][1]["tags"]["title"] == "Second Chapter"
print(json.dumps({
    "status": "passed",
    "output": str(OUTPUT),
    "manifest": result["manifest"],
    "duration_seconds": completed["verified_duration_seconds"],
    "chapter_timing": completed["chapter_timing"],
    "resume_reused_chunks": 1,
}, indent=2))

