from __future__ import annotations

import json
import os
import resource
import signal
import subprocess
import sys
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from ebooklib import epub

from epub_to_m4b import pipeline
from epub_to_m4b.epub_reader import Book, Chapter, TextSegment, inspect_epub
from epub_to_m4b.events import Reporter
from epub_to_m4b.speech import KokoroEngine, PlannedChunk, paragraphs_from_text, performance_core_count, plan_chunks


ENGINE_ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = ENGINE_ROOT.parent
MODELS_DIR = ENGINE_ROOT / "models"
MODEL_PATH = MODELS_DIR / "kokoro-v1.0.onnx"
VOICES_PATH = MODELS_DIR / "voices-v1.0.bin"


_SAMPLE_PARAGRAPHS = [
    (
        "At dawn, the harbor bell rang three times across the water; every vessel in the outer "
        "basin answered with a slow lantern signal. Captain Mercer checked the tide table, folded "
        "the damp chart into his coat pocket, and stepped onto the stone quay before the mist cleared."
    ),
    (
        "\"We have forty minutes before the current turns,\" he told the helmsman, pointing toward "
        "the northern channel where two buoys bobbed in the swell. The crew stowed the coiled lines, "
        "trimmed the lantern wicks, and waited for the lock gates to swing open."
    ),
    (
        "Further inland, the railway platform was quiet save for the steady hiss of a waiting engine "
        "and the tap of telegraph keys inside the brick office. Three trunks, a brass barometer, and "
        "a cedar case of maps sat beside the ticket window under the warm yellow lamp."
    ),
    (
        "By noon the sun broke cleanly through the high clouds, turning the slate roofs silver and "
        "drying the cobblestones along Market Street. Shopkeepers propped open their oak doors, "
        "counted the morning loaves, and watched the post cart rattle up the hill toward the square."
    ),
]


def _build_test_epub(destination: Path, *, chapters_count: int = 4, repeats_per_chapter: int = 4) -> Path:
    book = epub.EpubBook()
    book.set_identifier(f"bookvoiced-parallel-test-{uuid.uuid4().hex[:8]}")
    book.set_title("Harbor Signals and Inland Roads")
    book.set_language("en")
    book.add_author("BookVoiced Performance Check")

    spine: list[object] = ["nav"]
    toc: list[epub.Link] = []
    for chapter_idx in range(1, chapters_count + 1):
        title = f"Chapter {chapter_idx}: Passage {chapter_idx}"
        paragraphs = []
        for rep in range(repeats_per_chapter):
            para = _SAMPLE_PARAGRAPHS[(chapter_idx + rep) % len(_SAMPLE_PARAGRAPHS)]
            paragraphs.append(f"<p>Section {chapter_idx}.{rep + 1}. {para}</p>")
        if chapter_idx == 2:
            paragraphs.append("<p>...</p>")
        item = epub.EpubHtml(title=title, file_name=f"chapter_{chapter_idx:02d}.xhtml", lang="en")
        item.content = (
            "<html xmlns='http://www.w3.org/1999/xhtml'>"
            f"<head><title>{title}</title></head>"
            f"<body><h1 id='ch-{chapter_idx}'>{title}</h1>{''.join(paragraphs)}</body>"
            "</html>"
        )
        book.add_item(item)
        spine.append(item)
        toc.append(epub.Link(f"chapter_{chapter_idx:02d}.xhtml", title, f"ch-{chapter_idx}"))

    book.add_item(epub.EpubNav())
    book.add_item(epub.EpubNcx())
    book.toc = tuple(toc)
    book.spine = spine
    destination.parent.mkdir(parents=True, exist_ok=True)
    epub.write_epub(str(destination), book, options={"raise_exceptions": True})
    return destination


def _check_phoneme_equivalence(book: Book) -> dict:
    engine = KokoroEngine(MODEL_PATH, VOICES_PATH, intra_op_threads=performance_core_count(), inter_op_threads=1)
    results = {}
    for voice, lang in (("af_heart", "en-us"), ("bm_george", "en-gb")):
        engine.language = lang
        all_chunks: list[PlannedChunk] = []
        skipped: list[str] = []
        for chapter in book.chapters:
            all_chunks.extend(plan_chunks(paragraphs_from_text(chapter.text), engine, skipped))
        assert len(all_chunks) >= 8, f"Expected at least 8 planned chunks, got {len(all_chunks)}"
        for idx, chunk in enumerate(all_chunks):
            expected = engine._engine.tokenizer.phonemize(chunk.text, lang=lang)
            assert chunk.phonemes == expected, (
                f"Phoneme mismatch at chunk {idx} ({lang}): {chunk.phonemes!r} != {expected!r}"
            )
            assert 0 < len(chunk.phonemes) <= engine.max_input_length

        original_phonemize = engine._engine.tokenizer.phonemize
        phonemize_calls = 0

        def counted_phonemize(*args, **kwargs):
            nonlocal phonemize_calls
            phonemize_calls += 1
            return original_phonemize(*args, **kwargs)

        engine._engine.tokenizer.phonemize = counted_phonemize
        try:
            for chunk in all_chunks[:3]:
                audio, rate = engine.synthesize(chunk.text, voice, 1.0, phonemes=chunk.phonemes)
                assert rate == engine.sample_rate and len(audio) > 0
        finally:
            engine._engine.tokenizer.phonemize = original_phonemize

        assert phonemize_calls == 0, f"Expected 0 tokenizer.phonemize calls during pre-phonemized synthesize, got {phonemize_calls}"
        results[lang] = {"chunks_checked": len(all_chunks), "skipped_count": len(skipped), "rephonemize_calls": phonemize_calls}
    return results


def _check_serial_vs_parallel_parity(epub_path: Path, work_dir: Path) -> dict:
    book = inspect_epub(epub_path)
    original_root = pipeline.ROOT
    try:
        pipeline.ROOT = work_dir / "serial"
        serial_out = work_dir / "serial.m4b"
        t0 = time.monotonic()
        serial_res = pipeline.convert_book(book, serial_out, "bm_george", 1.0, False, Reporter(), max_workers=1)
        serial_wall = time.monotonic() - t0
        serial_manifest = json.loads(Path(serial_res["manifest"]).read_text(encoding="utf-8"))

        pipeline.ROOT = work_dir / "parallel"
        parallel_out = work_dir / "parallel.m4b"
        t1 = time.monotonic()
        parallel_res = pipeline.convert_book(book, parallel_out, "bm_george", 1.0, False, Reporter(), max_workers=None)
        parallel_wall = time.monotonic() - t1
        parallel_manifest = json.loads(Path(parallel_res["manifest"]).read_text(encoding="utf-8"))
    finally:
        pipeline.ROOT = original_root

    assert serial_manifest["identity"] == parallel_manifest["identity"]
    assert sorted(serial_manifest["chunks"].keys()) == sorted(parallel_manifest["chunks"].keys())
    for chunk_id in serial_manifest["chunks"]:
        assert serial_manifest["chunks"][chunk_id]["text_sha256"] == parallel_manifest["chunks"][chunk_id]["text_sha256"]

    serial_chapters = serial_manifest["chapter_timing"]
    parallel_chapters = parallel_manifest["chapter_timing"]
    assert len(serial_chapters) == len(parallel_chapters) == len(book.chapters)

    max_start_delta = 0.0
    max_end_delta = 0.0
    max_dur_delta = 0.0
    for sc, pc in zip(serial_chapters, parallel_chapters):
        assert sc["title"] == pc["title"]
        start_delta = abs(sc["start_seconds"] - pc["start_seconds"])
        end_delta = abs(sc["end_seconds"] - pc["end_seconds"])
        dur_delta = abs((sc["end_seconds"] - sc["start_seconds"]) - (pc["end_seconds"] - pc["start_seconds"]))
        max_start_delta = max(max_start_delta, start_delta)
        max_end_delta = max(max_end_delta, end_delta)
        max_dur_delta = max(max_dur_delta, dur_delta)

    assert max_start_delta <= 0.15, f"Chapter start drift {max_start_delta:.4f}s exceeded 0.15s"
    assert max_end_delta <= 0.15, f"Chapter end drift {max_end_delta:.4f}s exceeded 0.15s"
    assert max_dur_delta <= 0.15, f"Chapter duration drift {max_dur_delta:.4f}s exceeded 0.15s"

    return {
        "chunks": len(parallel_manifest["chunks"]),
        "chapters": len(parallel_chapters),
        "serial_seconds": round(serial_wall, 3),
        "parallel_seconds": round(parallel_wall, 3),
        "max_start_delta_s": round(max_start_delta, 4),
        "max_end_delta_s": round(max_end_delta, 4),
        "max_duration_delta_s": round(max_dur_delta, 4),
    }


def _subprocess_env(home_dir: Path) -> dict[str, str]:
    env = os.environ.copy()
    env["EPUB_TO_M4B_HOME"] = str(home_dir)
    env["EPUB_TO_M4B_MODELS"] = str(MODELS_DIR)
    env["PYTHONUNBUFFERED"] = "1"
    ffmpeg_bin = REPO_ROOT / "build" / "portable" / "ffmpeg-install" / "bin"
    if (ffmpeg_bin / "ffmpeg").is_file():
        env["EPUB_TO_M4B_BIN"] = str(ffmpeg_bin)
    src_path = str(ENGINE_ROOT / "src")
    existing_pp = env.get("PYTHONPATH", "")
    env["PYTHONPATH"] = f"{src_path}:{existing_pp}" if existing_pp else src_path
    return env


def _check_real_sigint_cancel_and_resume(epub_path: Path, work_dir: Path) -> dict:
    home_dir = work_dir / "sigint-home"
    output_path = work_dir / "sigint-book.m4b"
    env = _subprocess_env(home_dir)

    proc = subprocess.Popen(
        [
            sys.executable,
            "-m",
            "epub_to_m4b",
            "convert",
            str(epub_path),
            "--output",
            str(output_path),
            "--voice",
            "bm_george",
            "--yes",
            "--json-progress",
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        env=env,
    )
    assert proc.stdout is not None
    sigint_sent_at: float | None = None
    chunks_before_cancel = 0
    for line in proc.stdout:
        line = line.strip()
        if not line:
            continue
        event = json.loads(line)
        if (
            event.get("event") == "progress"
            and event.get("phase") == "synthesis"
            and not event.get("cached")
            and event.get("chunk") is not None
        ):
            chunks_before_cancel += 1
            if chunks_before_cancel >= 3 and sigint_sent_at is None:
                sigint_sent_at = time.monotonic()
                proc.send_signal(signal.SIGINT)

    assert sigint_sent_at is not None, "Did not observe 3 synthesis chunks before process exited."
    stderr = proc.stderr.read() if proc.stderr else ""
    returncode = proc.wait(timeout=10)
    cancel_seconds = time.monotonic() - sigint_sent_at

    assert returncode == 130, f"Expected exit code 130 after SIGINT, got {returncode} (stderr={stderr!r})"
    assert cancel_seconds < 8.0, f"SIGINT cancel took {cancel_seconds:.2f}s (must be < 8s)"
    assert not output_path.exists(), "Cancelled conversion left an M4B file."
    leftover_tmps = list(home_dir.rglob("*.wav.tmp")) + list(work_dir.glob("*.partial.m4b"))
    assert not leftover_tmps, f"Leftover temp files after SIGINT: {leftover_tmps}"

    manifests = list((home_dir / "jobs").glob("*/*/manifest.json"))
    assert len(manifests) == 1, f"Expected 1 manifest, got {manifests}"
    partial_manifest = json.loads(manifests[0].read_text(encoding="utf-8"))
    assert partial_manifest["state"] == "interrupted", partial_manifest["state"]
    saved_chunks = len(partial_manifest["chunks"])
    assert saved_chunks >= 3, f"Expected at least 3 saved chunks, got {saved_chunks}"

    resume_proc = subprocess.run(
        [
            sys.executable,
            "-m",
            "epub_to_m4b",
            "convert",
            str(epub_path),
            "--output",
            str(output_path),
            "--voice",
            "bm_george",
            "--yes",
            "--json-progress",
        ],
        capture_output=True,
        text=True,
        env=env,
        check=False,
    )
    assert resume_proc.returncode == 0, f"Resume failed: {resume_proc.stderr}"
    reused_count = 0
    synthesized_count = 0
    completed_event = None
    for line in resume_proc.stdout.splitlines():
        if not line.strip():
            continue
        event = json.loads(line)
        if event.get("event") == "progress" and event.get("phase") == "synthesis":
            if event.get("cached") is True and event.get("chunk") is not None:
                reused_count += 1
            elif event.get("cached") is False and event.get("chunk") is not None:
                synthesized_count += 1
        elif event.get("event") == "complete":
            completed_event = event

    assert reused_count == saved_chunks, f"Expected {saved_chunks} reused chunks on resume, got {reused_count}"
    assert completed_event is not None and output_path.is_file()
    final_manifest = json.loads(manifests[0].read_text(encoding="utf-8"))
    assert final_manifest["state"] == "verified"
    return {
        "cancel_seconds": round(cancel_seconds, 3),
        "saved_chunks_on_cancel": saved_chunks,
        "reused_chunks_on_resume": reused_count,
        "remaining_synthesized": synthesized_count,
        "total_chunks": len(final_manifest["chunks"]),
    }


def _run_benchmark_worker(mode: str, chunks_json: str) -> int:
    from kokoro_onnx import Kokoro

    items = json.loads(chunks_json)
    perf_cores = performance_core_count()
    voice = "bm_george"
    lang = "en-gb"

    t_load0 = time.monotonic()
    if mode == "baseline":
        kokoro = Kokoro(str(MODEL_PATH), str(VOICES_PATH))
        # Warm up one short call outside timed audio loop? No, include real synthesis of all chunks.
        load_seconds = time.monotonic() - t_load0
        t_synth0 = time.monotonic()
        total_samples = 0
        sample_rate = 24000
        for item in items:
            audio, sample_rate = kokoro.create(item["text"], voice=voice, speed=1.0, lang=lang, is_phonemes=False)
            total_samples += len(audio)
        synth_seconds = time.monotonic() - t_synth0
    elif mode == "single_perf_cores":
        engine = KokoroEngine(
            MODEL_PATH,
            VOICES_PATH,
            intra_op_threads=perf_cores,
            inter_op_threads=1,
            allow_spinning=True,
        )
        engine.language = lang
        load_seconds = time.monotonic() - t_load0
        t_synth0 = time.monotonic()
        total_samples = 0
        sample_rate = engine.sample_rate
        for item in items:
            audio, sample_rate = engine.synthesize(item["text"], voice, 1.0, phonemes=item["phonemes"])
            total_samples += len(audio)
        synth_seconds = time.monotonic() - t_synth0
    elif mode == "parallel_perf_cores":
        engine = KokoroEngine(
            MODEL_PATH,
            VOICES_PATH,
            intra_op_threads=2,
            inter_op_threads=1,
            allow_spinning=False,
        )
        engine.language = lang
        load_seconds = time.monotonic() - t_load0
        t_synth0 = time.monotonic()
        sample_rate = engine.sample_rate
        with ThreadPoolExecutor(max_workers=perf_cores) as executor:
            results = list(
                executor.map(
                    lambda item: engine.synthesize(item["text"], voice, 1.0, phonemes=item["phonemes"]),
                    items,
                )
            )
        total_samples = sum(len(audio) for audio, _ in results)
        synth_seconds = time.monotonic() - t_synth0
    else:
        raise ValueError(f"Unknown benchmark mode: {mode}")

    audio_seconds = total_samples / sample_rate
    peak_rss_mb = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / (1024 * 1024)
    print(
        json.dumps(
            {
                "mode": mode,
                "perf_cores": perf_cores,
                "chunks": len(items),
                "audio_seconds": round(audio_seconds, 2),
                "load_seconds": round(load_seconds, 3),
                "synth_seconds": round(synth_seconds, 3),
                "speed_x": round(audio_seconds / synth_seconds, 2),
                "peak_rss_mb": round(peak_rss_mb, 1),
            }
        ),
        flush=True,
    )
    return 0


def _check_benchmark() -> dict:
    engine = KokoroEngine(MODEL_PATH, VOICES_PATH, intra_op_threads=performance_core_count(), inter_op_threads=1)
    engine.language = "en-gb"
    paragraphs = [
        f"Paragraph {i + 1}. " + _SAMPLE_PARAGRAPHS[i % len(_SAMPLE_PARAGRAPHS)]
        for i in range(18)
    ]
    planned = plan_chunks(paragraphs, engine)
    payload = json.dumps([{"text": chunk.text, "phonemes": chunk.phonemes} for chunk in planned])
    env = _subprocess_env(ENGINE_ROOT / "build" / "bench-unused")
    results: dict[str, dict] = {}
    for mode in ("baseline", "single_perf_cores", "parallel_perf_cores"):
        proc = subprocess.run(
            [sys.executable, __file__, "--benchmark-worker", mode, payload],
            capture_output=True,
            text=True,
            env=env,
            check=True,
        )
        data = json.loads(proc.stdout.strip().splitlines()[-1])
        results[mode] = data

    base_speed = results["baseline"]["speed_x"]
    single_speed = results["single_perf_cores"]["speed_x"]
    parallel_speed = results["parallel_perf_cores"]["speed_x"]
    results["summary"] = {
        "single_vs_baseline": round(single_speed / base_speed, 2),
        "parallel_vs_baseline": round(parallel_speed / base_speed, 2),
        "parallel_peak_rss_mb": results["parallel_perf_cores"]["peak_rss_mb"],
    }
    assert parallel_speed > single_speed > base_speed, results
    assert results["summary"]["parallel_vs_baseline"] >= 1.5, results["summary"]
    return results


def main() -> int:
    if len(sys.argv) == 4 and sys.argv[1] == "--benchmark-worker":
        return _run_benchmark_worker(sys.argv[2], sys.argv[3])

    work_dir = ENGINE_ROOT / "build" / f"parallel-check-{uuid.uuid4().hex[:8]}"
    work_dir.mkdir(parents=True, exist_ok=True)
    small_epub = _build_test_epub(work_dir / "four-chapter-parity.epub", chapters_count=4, repeats_per_chapter=4)
    cancel_epub = _build_test_epub(work_dir / "four-chapter-cancel.epub", chapters_count=4, repeats_per_chapter=8)

    report = {
        "perf_cores": performance_core_count(),
        "phoneme_equivalence": _check_phoneme_equivalence(inspect_epub(small_epub)),
        "serial_vs_parallel": _check_serial_vs_parallel_parity(small_epub, work_dir),
        "sigint_cancel_resume": _check_real_sigint_cancel_and_resume(cancel_epub, work_dir),
        "benchmark": _check_benchmark(),
    }
    print(json.dumps({"status": "passed", **report}, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
