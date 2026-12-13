from __future__ import annotations

import json
import subprocess
import threading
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


class InterruptTrackingReporter(Reporter):
    def __init__(self, first_chunk_saved: threading.Event) -> None:
        super().__init__(json_mode=False)
        self.first_chunk_saved = first_chunk_saved

    def emit(self, event: str, **values) -> None:
        super().emit(event, **values)
        if (
            event == "progress"
            and values.get("phase") == "synthesis"
            and not values.get("cached")
            and values.get("chunk") is not None
        ):
            self.first_chunk_saved.set()


# A fresh job directory makes the interruption check repeatable even when the
# user's original completed fixture conversion already has cached chunks.
pipeline.ROOT = ROOT / "build" / f"resume-check-{uuid.uuid4().hex[:8]}"
book = inspect_epub(FIXTURE)
assert [chapter.title for chapter in book.chapters] == ["First Chapter", "Second Chapter"], [chapter.title for chapter in book.chapters]
assert [chapter.text for chapter in book.chapters] == [EXPECTED[1], EXPECTED[3]], [chapter.text for chapter in book.chapters]

actual_ensure_models = pipeline.ensure_models


def interrupt_after_one_generated_chunk(first_chunk_saved: threading.Event):
    def wrapped(reporter, *args, **kwargs):
        engine, manifest = actual_ensure_models(reporter, *args, **kwargs)
        original_synthesize = engine.synthesize
        lock = threading.Lock()
        calls = 0

        def interrupted_synthesize(text, voice, speed, *synth_args, **synth_kwargs):
            nonlocal calls
            with lock:
                calls += 1
                call_number = calls
            if call_number == 2:
                if not first_chunk_saved.wait(timeout=30):
                    raise AssertionError("Timed out waiting for the first chunk to save before interrupting.")
                raise KeyboardInterrupt
            return original_synthesize(text, voice, speed, *synth_args, **synth_kwargs)

        engine.synthesize = interrupted_synthesize
        return engine, manifest

    return wrapped


first_chunk_saved = threading.Event()
pipeline.ensure_models = interrupt_after_one_generated_chunk(first_chunk_saved)
try:
    pipeline.convert_book(book, OUTPUT, "af_heart", 1.0, False, InterruptTrackingReporter(first_chunk_saved))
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
assert not (manifest_path.parent / "encoding.m4a").exists()

resume_calls = 0
resume_lock = threading.Lock()


def count_resumed_synthesis(reporter, *args, **kwargs):
    engine, manifest = actual_ensure_models(reporter, *args, **kwargs)
    original_synthesize = engine.synthesize

    def counting_synthesize(text, voice, speed, *synth_args, **synth_kwargs):
        global resume_calls
        with resume_lock:
            resume_calls += 1
        return original_synthesize(text, voice, speed, *synth_args, **synth_kwargs)

    engine.synthesize = counting_synthesize
    return engine, manifest


class CompletionReporter(Reporter):
    reused_chunks = None

    def emit(self, event: str, **values) -> None:
        super().emit(event, **values)
        if event == "complete":
            self.reused_chunks = values["reused_chunks"]


reporter = CompletionReporter()
pipeline.ensure_models = count_resumed_synthesis
try:
    result = pipeline.convert_book(book, OUTPUT, "af_heart", 1.0, False, reporter)
finally:
    pipeline.ensure_models = actual_ensure_models

assert resume_calls == 1, f"Expected 1 chunk synthesized on resume, got {resume_calls}."
assert reporter.reused_chunks == 1, reporter.reused_chunks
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
assert not (manifest_path.parent / "encoding.m4a").exists()
assert not (manifest_path.parent / "assembled.wav").exists()

# Simulate a later cached chapter arriving before the missing earlier one.
# The result must decode to exactly the same samples as the resumed book.
def decoded_audio(path: Path) -> bytes:
    return subprocess.check_output([
        pipeline._find_binary("ffmpeg"), "-v", "error", "-nostdin", "-i", str(path),
        "-map", "0:a:0", "-map_metadata", "-1", "-c:a", "pcm_s16le", "-f", "wav", "pipe:1",
    ])


reordered = pipeline.ROOT / "reordered.m4a"
planned = [(chapter, 1, None) for chapter in book.chapters]
with pipeline._aac_stream(reordered, 24000, planned) as submit:
    for key in sorted(completed["chunks"], reverse=True):
        chunk = completed["chunks"][key]
        submit(chunk["chapter"], chunk["chunk"], manifest_path.parent / chunk["path"], chunk["frames"])
assert decoded_audio(reordered) == decoded_audio(OUTPUT), "Out-of-order completion changed the audiobook"
print(json.dumps({
    "status": "passed",
    "output": str(OUTPUT),
    "manifest": result["manifest"],
    "duration_seconds": completed["verified_duration_seconds"],
    "chapter_timing": completed["chapter_timing"],
    "resume_reused_chunks": reporter.reused_chunks,
}, indent=2))

