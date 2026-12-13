from __future__ import annotations

import hashlib
import io
import json
import os
import shutil
import subprocess
import tempfile
import time
import uuid
import wave
from concurrent.futures import FIRST_COMPLETED, Future, ThreadPoolExecutor, wait
from contextlib import contextmanager, suppress
from datetime import datetime, timezone
from pathlib import Path

from . import __version__
from .epub_reader import Book, Chapter
from .events import Reporter
from .models import ROOT, SUPPORTED_VOICES, ensure_models, sha256_file
from .speech import KokoroEngine, PlannedChunk, paragraphs_from_text, performance_core_count, plan_chunks, read_wav_info, save_wav


PIPELINE_VERSION = 2
BITRATE = "96k"


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _atomic_json(path: Path, value: dict) -> None:
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    os.replace(temporary, path)


def _find_binary(name: str) -> str:
    bundled = os.environ.get("EPUB_TO_M4B_BIN")
    if bundled:
        candidate = Path(bundled) / name
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
        raise RuntimeError(f"Bundled {name} is missing. Reinstall BookVoiced.")
    found = shutil.which(name)
    if found:
        return found
    for candidate in (Path("/opt/homebrew/bin") / name, Path("/usr/local/bin") / name):
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    raise RuntimeError(f"{name} was not found. Install FFmpeg, including {name}, and try again.")


def default_output(book: Book) -> Path:
    return book.path.with_suffix(".m4b")


def _voice_check(engine: KokoroEngine, voice: str) -> None:
    engine.language = "en-gb" if voice.startswith("b") else "en-us"
    if voice not in SUPPORTED_VOICES:
        raise ValueError(f"Choose one of the supported English voices: {', '.join(SUPPORTED_VOICES)}")
    if voice not in engine.voices():
        raise ValueError(f"The selected voice {voice!r} is not present in the verified Kokoro voice data.")


def make_preview(book: Book, chapter_number: int, voice: str, speed: float, output: Path, reporter: Reporter) -> dict:
    if not 0.5 <= speed <= 2.0:
        raise ValueError("Speed must be between 0.5 and 2.0.")
    if not 1 <= chapter_number <= len(book.chapters):
        raise ValueError(f"Chapter number must be between 1 and {len(book.chapters)}.")
    engine, model_record = ensure_models(reporter)
    _voice_check(engine, voice)
    chapter = book.chapters[chapter_number - 1]
    preview_text = _preview_text(chapter.text, 700)
    if not preview_text:
        raise ValueError("This chapter has no text available for a voice preview.")
    phonemes_text = engine.phonemize(preview_text)
    if len(phonemes_text) > engine.max_input_length:
        pieces = plan_chunks([preview_text], engine)
        if not pieces:
            raise ValueError("The selected EPUB passage contains no speakable text.")
        preview_text = pieces[0].text
        phonemes_text = pieces[0].phonemes
    if not phonemes_text:
        raise ValueError("The selected EPUB passage contains no speakable text.")
    reporter.emit("progress", phase="preview", current=0, total=1, message=f"Generating an EPUB text preview using {voice}…")
    samples, rate = engine.synthesize(preview_text, voice, speed, phonemes=phonemes_text)
    temporary = output.with_suffix(output.suffix + ".tmp")
    save_wav(temporary, samples, rate)
    output.parent.mkdir(parents=True, exist_ok=True)
    os.replace(temporary, output)
    result = {
        "path": str(output),
        "voice": voice,
        "speed": speed,
        "chapter": chapter_number,
        "chapter_title": chapter.title,
        "text": preview_text,
        "character_count": len(preview_text),
        "duration_seconds": len(samples) / rate,
        "model_sha256": model_record["files"]["kokoro-v1_0-mlx.safetensors"]["sha256"],
    }
    reporter.emit("preview_ready", **result)
    return result


def _preview_text(text: str, limit: int) -> str:
    clean = " ".join(text.split())
    if len(clean) <= limit:
        return clean
    snippet = clean[:limit]
    last_sentence = max(snippet.rfind(mark) for mark in ".!?…")
    last_space = snippet.rfind(" ")
    cut = last_sentence + 1 if last_sentence >= int(limit * 0.5) else last_space
    return snippet[:cut].strip() if cut > 0 else snippet.strip()


def _identity(book: Book, engine: KokoroEngine, model_record: dict, voice: str, speed: float) -> dict:
    return {
        "pipeline_version": PIPELINE_VERSION,
        "application_version": __version__,
        "epub_sha256": book.sha256,
        "model_name": engine.version,
        "model_sha256": model_record["model_identity_sha256"],
        "voices_sha256": model_record["files"]["voices-v1.0.bin"]["sha256"],
        "voice": voice,
        "speed": float(speed),
        "sample_rate": engine.sample_rate,
        "aac_bitrate": BITRATE,
    }


def _safe_output_path(book: Book, output: str | Path | None) -> Path:
    destination = Path(output).expanduser().resolve() if output else default_output(book).resolve()
    if destination.suffix.lower() != ".m4b":
        raise ValueError("The output filename must end in .m4b.")
    if destination == book.path:
        raise ValueError("The M4B output cannot replace the EPUB input.")
    destination.parent.mkdir(parents=True, exist_ok=True)
    return destination


def convert_book(
    book: Book,
    output: str | Path | None,
    voice: str,
    speed: float,
    overwrite: bool,
    reporter: Reporter,
    ignored_sections: list[int] | None = None,
    max_workers: int | None = None,
) -> dict:
    if not 0.5 <= speed <= 2.0:
        raise ValueError("Speed must be between 0.5 and 2.0.")
    destination = _safe_output_path(book, output)
    if destination.exists() and not overwrite:
        raise FileExistsError(f"Output already exists and was left untouched: {destination}. Choose another path or pass --overwrite explicitly.")

    run_started = time.monotonic()
    perf_cores = performance_core_count()
    requested_workers = perf_cores if max_workers is None else max(1, max_workers)
    use_parallel = requested_workers > 1 and (len(book.chapters) > 1 or book.character_count > 800)
    engine, model_record = ensure_models(reporter)
    if max_workers is None:
        # The engine computes one chunk while another worker saves the previous one.
        requested_workers = max(1, getattr(engine, "preferred_workers", requested_workers))
    _voice_check(engine, voice)
    planned: list[tuple[Chapter, int, PlannedChunk]] = []
    per_chapter: dict[int, list[tuple[int, PlannedChunk]]] = {}
    unspoken: list[dict[str, str]] = []
    for chapter in book.chapters:
        skipped: list[str] = []
        chapter_chunks = plan_chunks(paragraphs_from_text(chapter.text), engine, skipped)
        unspoken.extend({"chapter": chapter.title, "text": text, "reason": "punctuation-only text produced no English phonemes"} for text in skipped)
        per_chapter[chapter.index] = []
        for chunk_index, chunk in enumerate(chapter_chunks, start=1):
            per_chapter[chapter.index].append((chunk_index, chunk))
            planned.append((chapter, chunk_index, chunk))
    if not planned:
        raise ValueError("No narratable text chunks were extracted from the EPUB.")
    if unspoken:
        examples = ", ".join(repr(entry["text"]) for entry in unspoken[:3])
        notice = f"{len(unspoken)} punctuation-only text segment(s) will not be spoken (examples: {examples}); full text remains in the inspection report."
        reporter.emit("content_notice", count=len(unspoken), examples=[entry["text"] for entry in unspoken[:10]], message=notice)

    identity = _identity(book, engine, model_record, voice, speed)
    if ignored_sections:
        identity["ignored_sections"] = sorted(ignored_sections)
    key = hashlib.sha256(json.dumps(identity, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    job_dir = ROOT / "jobs" / book.sha256[:16] / key[:20]
    job_dir.mkdir(parents=True, exist_ok=True)
    manifest_path = job_dir / "manifest.json"
    manifest = {
        "identity": identity,
        "job_key": key,
        "epub_path": str(book.path),
        "title": book.title,
        "author": book.author,
        "language": book.language,
        "chapter_titles": [chapter.title for chapter in book.chapters],
        "started_at": _now(),
        "updated_at": _now(),
        "state": "in_progress",
        "chunks": {},
        "warnings": book.warnings,
        "unspoken_visible_text": unspoken,
    }
    if manifest_path.exists():
        existing = json.loads(manifest_path.read_text(encoding="utf-8"))
        if existing.get("identity") != identity:
            raise RuntimeError("The existing recovery manifest does not match this job; refusing to reuse it.")
        manifest = existing
        manifest["state"] = "in_progress"
        manifest["updated_at"] = _now()
        manifest["error"] = None
    manifest["unspoken_visible_text"] = unspoken
    manifest["engine"] = model_record.get("backend", engine.backend)
    _atomic_json(manifest_path, manifest)

    total = len(planned)
    aac_path = job_dir / "encoding.m4a"
    metadata_path = job_dir / "chapters.ffmeta"
    cover_path: Path | None = None
    temporary_output = destination.parent / f".{destination.stem}.{key[:12]}.partial.m4b"
    for temporary in (aac_path, metadata_path.with_suffix(".tmp"), temporary_output):
        temporary.unlink(missing_ok=True)

    def _synthesize_chunk(
        item: tuple[Chapter, int, PlannedChunk, str, str, Path, str],
    ) -> tuple[Chapter, int, str, str, str, int, int, str, str]:
        chapter, chunk_index, chunk, chunk_id, relative_path, chunk_path, text_hash = item
        temporary_chunk = chunk_path.with_suffix(".wav.tmp")
        temporary_chunk.unlink(missing_ok=True)
        try:
            samples, sample_rate = engine.synthesize(chunk.text, voice, speed, phonemes=chunk.phonemes)
            frames = save_wav(temporary_chunk, samples, sample_rate)
            os.replace(temporary_chunk, chunk_path)
            audio_sha256 = sha256_file(chunk_path)
        except BaseException:
            temporary_chunk.unlink(missing_ok=True)
            raise
        return chapter, chunk_index, chunk_id, relative_path, text_hash, frames, sample_rate, audio_sha256, engine.active_backend

    completed_count = 0

    def _record_completed_chunk(
        result: tuple[Chapter, int, str, str, str, int, int, str, str],
        *,
        emit_progress: bool,
    ) -> None:
        nonlocal completed_count
        chapter, chunk_index, chunk_id, relative_path, text_hash, frames, sample_rate, audio_sha256, backend = result
        manifest["chunks"][chunk_id] = {
            "chapter": chapter.index,
            "chapter_title": chapter.title,
            "chunk": chunk_index,
            "text_sha256": text_hash,
            "audio_sha256": audio_sha256,
            "path": relative_path,
            "frames": frames,
            "sample_rate": sample_rate,
            "seconds": frames / sample_rate,
            "complete": True,
            "engine": backend,
        }
        manifest["updated_at"] = _now()
        _atomic_json(manifest_path, manifest)
        completed_count += 1
        if emit_progress:
            submit_audio(chapter.index, chunk_index, job_dir / relative_path, frames)
            reporter.emit(
                "progress",
                phase="synthesis",
                current=completed_count,
                total=total,
                cached=False,
                chapter=chapter.index,
                chunk=chunk_index,
                message=f"Narrated {completed_count:,} of {total:,} chunks ({chapter.title})",
            )

    try:
        pending_work: list[tuple[Chapter, int, PlannedChunk, str, str, Path, str]] = []
        with _aac_stream(aac_path, engine.sample_rate, planned) as submit_audio:
            for chapter, chunk_index, chunk in planned:
                chunk_id = f"{chapter.index:04d}-{chunk_index:05d}"
                relative_path = f"chunks/chapter-{chapter.index:04d}/chunk-{chunk_index:05d}.wav"
                chunk_path = job_dir / relative_path
                text_hash = hashlib.sha256(chunk.text.encode("utf-8")).hexdigest()
                cached = manifest["chunks"].get(chunk_id)
                valid_cache = False
                frames = 0
                if cached and cached.get("text_sha256") == text_hash and chunk_path.is_file():
                    try:
                        frames, rate = read_wav_info(chunk_path)
                        valid_cache = (
                            rate == engine.sample_rate
                            and frames == cached.get("frames")
                            and sha256_file(chunk_path) == cached.get("audio_sha256")
                        )
                    except Exception:
                        valid_cache = False
                if valid_cache:
                    submit_audio(chapter.index, chunk_index, chunk_path, frames)
                    completed_count += 1
                    reporter.emit(
                        "progress",
                        phase="synthesis",
                        current=completed_count,
                        total=total,
                        cached=True,
                        chapter=chapter.index,
                        chunk=chunk_index,
                        message=f"Reusing verified chunk {completed_count:,} of {total:,} ({chapter.title})",
                    )
                else:
                    pending_work.append((chapter, chunk_index, chunk, chunk_id, relative_path, chunk_path, text_hash))

            # Only chunks validated before synthesis count as reused on this run.
            reused_chunks = completed_count
            if pending_work:
                for parent in {item[5].parent for item in pending_work}:
                    parent.mkdir(parents=True, exist_ok=True)
                reporter.emit(
                    "progress",
                    phase="synthesis",
                    current=completed_count,
                    total=total,
                    cached=False,
                    message=f"Narrating {completed_count:,} of {total:,} chunks…",
                )
                worker_count = min(requested_workers, len(pending_work)) if use_parallel else 1
                if worker_count == 1:
                    for item in pending_work:
                        _record_completed_chunk(_synthesize_chunk(item), emit_progress=True)
                else:
                    work_iter = iter(pending_work)
                    executor = ThreadPoolExecutor(max_workers=worker_count)
                    in_flight: set[Future] = set()
                    try:
                        for _ in range(worker_count):
                            item = next(work_iter, None)
                            if item is None:
                                break
                            in_flight.add(executor.submit(_synthesize_chunk, item))
                        while in_flight:
                            done, _ = wait(in_flight, timeout=0.25, return_when=FIRST_COMPLETED)
                            for future in done:
                                in_flight.discard(future)
                                result = future.result()
                                _record_completed_chunk(result, emit_progress=True)
                                next_item = next(work_iter, None)
                                if next_item is not None:
                                    in_flight.add(executor.submit(_synthesize_chunk, next_item))
                    except BaseException:
                        if hasattr(engine, "cancel"):
                            engine.cancel()
                        executor.shutdown(wait=False, cancel_futures=True)
                        try:
                            while in_flight:
                                done, _ = wait(in_flight, timeout=0.25, return_when=FIRST_COMPLETED)
                                for future in done:
                                    in_flight.discard(future)
                                    if future.cancelled():
                                        continue
                                    try:
                                        result = future.result()
                                    except BaseException:
                                        continue
                                    _record_completed_chunk(result, emit_progress=False)
                            executor.shutdown(wait=True, cancel_futures=True)
                        except BaseException:
                            executor.shutdown(wait=False, cancel_futures=True)
                        raise
                    else:
                        executor.shutdown(wait=True)

            reporter.emit("progress", phase="assembly", message="Finishing the audio stream…")

        chapter_records = _chapter_timing(book, per_chapter, manifest["chunks"], engine.sample_rate)
        _write_ffmetadata(metadata_path, book, chapter_records)
        cover_path = _prepare_cover(book, job_dir)
        duration = chapter_records[-1]["end_seconds"]
        _package_m4b(aac_path, metadata_path, cover_path, temporary_output, duration, reporter)
        reporter.emit("progress", phase="verification", message="Checking chapters, metadata, and the complete audio stream…")
        probe = _probe_and_verify(temporary_output, book, chapter_records, duration)
        _publish_verified(temporary_output, destination, overwrite)
        manifest["state"] = "verified"
        manifest["updated_at"] = _now()
        manifest["output_path"] = str(destination)
        manifest["output_sha256"] = sha256_file(destination)
        manifest["output_bytes"] = destination.stat().st_size
        manifest["verified_duration_seconds"] = float(probe["format"]["duration"])
        manifest["conversion_seconds"] = round(time.monotonic() - run_started, 3)
        manifest["chapter_timing"] = chapter_records
        manifest["completed_at"] = _now()
        manifest["error"] = None
        _atomic_json(manifest_path, manifest)
        reporter.emit(
            "complete",
            path=str(destination),
            duration_seconds=manifest["verified_duration_seconds"],
            conversion_seconds=manifest["conversion_seconds"],
            chapter_count=len(chapter_records),
            reused_chunks=reused_chunks,
            message=f"Verified M4B created: {destination} ({manifest['conversion_seconds']:.1f}s conversion time)",
        )
        return {"path": str(destination), "manifest": str(manifest_path), "probe": probe, "conversion_seconds": manifest["conversion_seconds"]}
    except KeyboardInterrupt:
        temporary_output.unlink(missing_ok=True)
        manifest["state"] = "interrupted"
        manifest["updated_at"] = _now()
        manifest["error"] = "Conversion interrupted; verified chunks are available for resume."
        _atomic_json(manifest_path, manifest)
        reporter.emit("interrupted", message="Conversion interrupted. Completed chunks are saved and can be resumed.")
        raise
    except Exception as error:
        temporary_output.unlink(missing_ok=True)
        manifest["state"] = "failed"
        manifest["updated_at"] = _now()
        manifest["error"] = str(error)
        _atomic_json(manifest_path, manifest)
        raise
    finally:
        aac_path.unlink(missing_ok=True)


@contextmanager
def _aac_stream(output: Path, sample_rate: int, planned):
    """Feed one continuous AAC encoder in reading order, even on a partial resume."""
    # The bundled FFmpeg accepts WAV on stdin. The total is unknown until the
    # last chunk, so send a single empty header and read PCM until EOF.
    header = io.BytesIO()
    with wave.open(header, "wb") as wav:
        wav.setparams((1, 2, sample_rate, 0, "NONE", "not compressed"))
    command = [
        _find_binary("ffmpeg"), "-hide_banner", "-nostdin", "-y", "-loglevel", "error",
        "-f", "wav", "-ignore_length", "1", "-i", "pipe:0",
        "-c:a", "aac", "-profile:a", "aac_low", "-b:a", BITRATE, str(output),
    ]
    # A full stderr pipe must never block the encoder while we write stdin.
    with tempfile.TemporaryFile() as errors:
        process = subprocess.Popen(command, stdin=subprocess.PIPE, stderr=errors)
        stream = process.stdin
        assert stream is not None
        ready = {}
        next_index = 0

        def submit(chapter: int, chunk: int, path: Path, frames: int) -> None:
            nonlocal next_index
            # Only freshly recorded or explicitly revalidated chunks enter here.
            # A completed later chunk waits on disk, never in an in-memory audio queue.
            ready[chapter, chunk] = (path, frames)
            while next_index < len(planned):
                section, number, _ = planned[next_index]
                item = ready.pop((section.index, number), None)
                if item is None:
                    break
                source, expected = item
                with wave.open(str(source), "rb") as wav:
                    if (wav.getnchannels(), wav.getsampwidth(), wav.getframerate(), wav.getnframes()) != (1, 2, sample_rate, expected):
                        raise RuntimeError(f"Unexpected audio format or length in {source.name}.")
                    pcm = wav.readframes(expected)
                if len(pcm) != expected * 2:
                    raise RuntimeError(f"Incomplete speech audio in {source.name}.")
                stream.write(pcm)
                next_index += 1

        try:
            stream.write(header.getvalue())
            yield submit
            if next_index != len(planned):
                raise RuntimeError("Not all speech chunks were supplied to the AAC encoder.")
            stream.close()
            if process.wait() != 0:
                raise BrokenPipeError
        except BrokenPipeError as error:
            errors.seek(0)
            detail = errors.read(4096).decode(errors="replace").strip()
            raise RuntimeError(f"AAC encoding failed: {detail or 'FFmpeg closed the audio stream.'}") from error
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            with suppress(BrokenPipeError):
                stream.close()


def _chapter_timing(book: Book, per_chapter: dict[int, list[tuple[int, PlannedChunk]]], chunks: dict, sample_rate: int) -> list[dict]:
    records = []
    cursor_frames = 0
    for chapter in book.chapters:
        entries = per_chapter.get(chapter.index, [])
        if not entries:
            continue
        start_frames = cursor_frames
        for chunk_index, _ in entries:
            chunk_id = f"{chapter.index:04d}-{chunk_index:05d}"
            record = chunks.get(chunk_id)
            if not record or record.get("complete") is not True:
                raise RuntimeError(f"The recovery manifest is missing completed audio for {chunk_id}.")
            cursor_frames += int(record["frames"])
        records.append({
            "index": chapter.index,
            "title": chapter.title,
            "start_frames": start_frames,
            "end_frames": cursor_frames,
            "start_seconds": start_frames / sample_rate,
            "end_seconds": cursor_frames / sample_rate,
        })
    return records


def _escape_ffmetadata(value: str) -> str:
    value = " ".join(value.replace("\r", " ").replace("\n", " ").split())
    for char in ("\\", "=", ";", "#"):
        value = value.replace(char, "\\" + char)
    return value


def _write_ffmetadata(path: Path, book: Book, chapters: list[dict]) -> None:
    lines = [
        ";FFMETADATA1",
        f"title={_escape_ffmetadata(book.title)}",
        f"artist={_escape_ffmetadata(book.author)}",
        f"album_artist={_escape_ffmetadata(book.author)}",
    ]
    for chapter in chapters:
        start_ms = round(chapter["start_seconds"] * 1000)
        end_ms = max(start_ms + 1, round(chapter["end_seconds"] * 1000))
        lines.extend([
            "[CHAPTER]",
            "TIMEBASE=1/1000",
            f"START={start_ms}",
            f"END={end_ms}",
            f"title={_escape_ffmetadata(chapter['title'])}",
        ])
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def _prepare_cover(book: Book, job_dir: Path) -> Path | None:
    if not book.cover:
        return None
    media_type, content = book.cover
    extension = {"image/jpeg": ".jpg", "image/jpg": ".jpg", "image/png": ".png"}.get(media_type.lower())
    if extension is None:
        return None
    destination = job_dir / f"cover{extension}"
    destination.write_bytes(content)
    return destination


def _run_progress_command(command: list[str], reporter: Reporter, phase: str, duration: float | None = None) -> None:
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, bufsize=1)
    last_percent = -1
    try:
        assert process.stdout is not None
        for line in process.stdout:
            line = line.strip()
            if line.startswith("out_time_us=") and duration and duration > 0:
                try:
                    seconds = int(line.partition("=")[2]) / 1_000_000
                except ValueError:
                    continue
                percent = min(99, int(seconds * 100 / duration))
                if percent >= last_percent + 5:
                    last_percent = percent
                    reporter.emit("progress", phase=phase, current=percent, total=100, message=f"Packaging M4B: {percent}%")
        stderr = process.stderr.read() if process.stderr else ""
        status = process.wait()
    except KeyboardInterrupt:
        process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        raise
    if status != 0:
        raise RuntimeError(f"FFmpeg failed ({status}): {stderr.strip() or 'no diagnostic output'}")


def _package_m4b(
    aac_path: Path,
    metadata_path: Path,
    cover_path: Path | None,
    output_path: Path,
    duration: float,
    reporter: Reporter,
) -> None:
    command = [
        _find_binary("ffmpeg"), "-hide_banner", "-nostdin", "-y", "-loglevel", "error",
        "-stats_period", "2", "-progress", "pipe:1",
        "-i", str(aac_path), "-f", "ffmetadata", "-i", str(metadata_path),
    ]
    if cover_path:
        command.extend(["-i", str(cover_path)])
    command.extend([
        "-map", "0:a:0", "-map_metadata", "1", "-map_chapters", "1",
        "-c:a", "copy", "-movflags", "+faststart",
    ])
    if cover_path:
        command.extend(["-map", "2:v:0", "-c:v", "copy", "-disposition:v:0", "attached_pic", "-metadata:s:v:0", "title=Cover", "-metadata:s:v:0", "comment=Cover (front)"])
    command.append(str(output_path))
    reporter.emit("progress", phase="packaging", current=0, total=100, message="Writing the audiobook and chapter markers…")
    _run_progress_command(command, reporter, "packaging", duration)
    if not output_path.is_file() or output_path.stat().st_size < 10_000:
        raise RuntimeError("FFmpeg did not create a plausible M4B file.")


def _probe_and_verify(path: Path, book: Book, expected_chapters: list[dict], expected_duration: float) -> dict:
    probe_command = [
        _find_binary("ffprobe"), "-v", "error", "-show_format", "-show_streams", "-show_chapters", "-of", "json", str(path),
    ]
    result = subprocess.run(probe_command, capture_output=True, text=True, check=False)
    if result.returncode != 0:
        raise RuntimeError(f"ffprobe could not read the output M4B: {result.stderr.strip()}")
    try:
        probe = json.loads(result.stdout)
    except json.JSONDecodeError as error:
        raise RuntimeError("ffprobe returned invalid JSON while checking the audiobook.") from error
    streams = probe.get("streams", [])
    audio = next((stream for stream in streams if stream.get("codec_type") == "audio"), None)
    if not audio or audio.get("codec_name") != "aac":
        raise RuntimeError("The output does not contain an AAC audio stream.")
    if book.cover and book.cover[0].lower() in {"image/png", "image/jpeg", "image/jpg"}:
        if not any(stream.get("disposition", {}).get("attached_pic") for stream in streams):
            raise RuntimeError("The output is missing its embedded cover artwork.")
    format_info = probe.get("format", {})
    if not any(name in format_info.get("format_name", "") for name in ("mov", "mp4", "m4a")):
        raise RuntimeError(f"The output container is not a readable M4B/MP4 family container: {format_info.get('format_name')}")
    try:
        actual_duration = float(format_info["duration"])
    except (KeyError, ValueError) as error:
        raise RuntimeError("The output is missing a valid duration.") from error
    if actual_duration <= 0 or abs(actual_duration - expected_duration) > max(2.0, expected_duration * 0.02):
        raise RuntimeError(f"Audiobook duration check failed: expected about {expected_duration:.2f}s, got {actual_duration:.2f}s.")
    chapters = probe.get("chapters", [])
    if len(chapters) != len(expected_chapters):
        raise RuntimeError(f"Chapter check failed: expected {len(expected_chapters)} chapters, found {len(chapters)}.")
    previous_end = -0.01
    for actual, expected in zip(chapters, expected_chapters):
        actual_title = actual.get("tags", {}).get("title", "")
        if actual_title != expected["title"]:
            raise RuntimeError(f"Chapter title mismatch: expected {expected['title']!r}, found {actual_title!r}.")
        try:
            start = float(actual["start_time"])
            end = float(actual["end_time"])
        except (KeyError, ValueError) as error:
            raise RuntimeError(f"Chapter {actual_title!r} has invalid timing metadata.") from error
        if start < previous_end - 0.05 or end <= start or end > actual_duration + 0.1:
            raise RuntimeError(f"Chapter {actual_title!r} has invalid or out-of-order timing.")
        expected_start = expected["start_seconds"]
        expected_end = expected["end_seconds"]
        if abs(start - expected_start) > 0.15 or abs(end - expected_end) > 0.15:
            raise RuntimeError(f"Chapter {actual_title!r} timing differs from its generated audio boundaries.")
        previous_end = end
    title = format_info.get("tags", {}).get("title")
    if title and title != book.title:
        raise RuntimeError(f"M4B title metadata mismatch: expected {book.title!r}, got {title!r}.")

    decode_command = [
        _find_binary("ffmpeg"), "-hide_banner", "-nostdin", "-v", "error", "-i", str(path), "-map", "0:a:0", "-f", "null", "-",
    ]
    decode = subprocess.run(decode_command, capture_output=True, text=True, check=False)
    if decode.returncode != 0:
        raise RuntimeError(f"Full-file audio decode failed: {decode.stderr.strip()}")
    return probe


def _publish_verified(temporary: Path, destination: Path, overwrite: bool) -> None:
    if overwrite:
        os.replace(temporary, destination)
        return
    try:
        os.link(temporary, destination)
        temporary.unlink()
    except FileExistsError as error:
        raise FileExistsError(f"Output appeared during conversion and was left untouched: {destination}") from error
    except OSError as error:
        raise RuntimeError(f"Could not safely publish without replacing an existing file: {error}") from error
