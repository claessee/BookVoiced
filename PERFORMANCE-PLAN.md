# Conversion speed and quality plan

Prepared 21 November 2026 on the owner's Mac mini (Apple M4 Pro, 8 performance
+ 4 efficiency cores, 24 GB). Every number below was measured on that Mac
unless marked as an estimate. Engine code lives in `Engine/src/epub_to_m4b/`.

## Status (21 November 2026, evening)

- **Done (uncommitted): steps 1–3 and 8.1** — parallel CPU synthesis, phonemize
  once, performance-core threads, and keeping the Mac awake during manual
  conversions. *Speechless* on the parallel CPU engine: 45.6 min (was 72.6 min).
- **Done (uncommitted): GPU narration with Apple MLX** — now the default engine,
  with the parallel CPU engine as automatic fallback (see `Engine/README.md`).
  The owner listened to a full MLX *Speechless* and approved the sound.
  Full-book result with the shipped frozen helper: *Speechless* (8.40 h, `bm_george`) in 20.7 min (24.3× real time), all 1,358 chunks on the GPU, verified M4B, 17 chapters; helper peak memory 0.54 GB plus about 3.7 GB GPU. That is 3.5× the original 72.6 min and 2.2× the parallel CPU engine.
- **Core ML (Neural Engine)** measured 41–43× real time through FluidAudio's
  Kokoro conversion, but it is half precision, third-party, Swift-only and has
  OS-specific crash reports; the owner rejected FluidAudio. Not pursued.
- Steps 4–7 and 8.2–8.5 remain open.

## Where the time goes today

Real conversions from the app's job records:

| Book | Audio | Conversion | Speed |
|---|---|---|---|
| Speechless | 8.46 h | 72.6 min | 6.99× real time |
| Brigadier Gerard Stories | 11.90 h | 105.6 min | 6.77× real time |

Breakdown for a whole book:

- **Speech synthesis (Kokoro, CPU): about 97% of the time.** Chunks are spoken
  strictly one at a time (`pipeline.py` lines 217–278).
- **AAC encoding: about 2.5%.** FFmpeg already runs at about 295× real time.
- **Final full-file decode check: about 0.2%.**
- **Chunk planning: about 5.5 s for a whole book** (Speechless: 13,088
  phonemizer calls). This is negligible.

So only synthesis matters for speed. Everything else is worth doing only for
quality, reliability or tidiness.

## Measured options

Short benchmark (151 s of speech, same text for every run):

| Setup | Speed | Change |
|---|---|---|
| Current: 1 chunk at a time, ONNX Runtime defaults | 7.69× | baseline |
| 1 chunk at a time, 8 threads (performance cores only) | 9.58× | +25% |
| 8 chunks at once, one shared model, 2 threads each | 12.97× | **+69%** |
| Core ML provider (Neural Engine/GPU via ONNX Runtime) | 7.28× | none; the faster ML Program format fails to load |

Kokoro's output is not bit-identical between two runs of the same text (the
model adds random variation), so parallel output cannot be checked by
comparing bytes. Checks must use durations, chunk counts and listening.

## Corrections to earlier advice

- **ONNX Runtime's Core ML add-on is ruled out.** It loads, but gives no
  speed-up on this model. (A native Core ML conversion was later measured at
  41–43×; see Status.)
- **Faster phonemization is not a speed win.** Planning takes about 5 seconds
  per book. The fix is still worth making because it makes parallel synthesis
  simpler and avoids repeated work (see step 2).
- **The manifest rewrite cost is real but small.** A 1,888-chunk book rewrites
  a manifest that grows to 874 KB, about 0.8 GB written in total. That's
  seconds to tens of seconds, not minutes.
- **MLX on the GPU** was later measured at 23–25× real time (see Status).

## Expected result

| | 12-hour book |
|---|---|
| Today | about 106 min |
| After steps 1–3 | **about 55–60 min** (estimate from 12.97× measured) |

---

## Phase 1: Speed (the main gain)

### 1. Speak chunks in parallel — about 1.7× faster

`pipeline.py`, `speech.py`.

- Create **one** ONNX Runtime session with `intra_op_num_threads=2`,
  `inter_op_num_threads=1` and thread spinning off, using `Kokoro.from_session`.
  One session means one copy of the 325 MB model.
- Run chunks through a thread pool sized to the performance-core count
  (`sysctl hw.perflevel0.physicalcpu`: 8 on this Mac, 4 on a base M-series).
  ONNX Runtime releases Python's lock during inference and is safe to call
  from several threads.
- Keep everything else per chunk the same: write the WAV to a temporary file,
  rename it into place, then record it in the manifest. Only the main thread
  writes the manifest, so writes never race.
- Report progress as chunks finish ("412 of 1,888"), not in strict order.
- Reused chunks are still checked first, so resuming an old job keeps working.
  **Do not change chunk text or the job key in this step**, so jobs already
  in progress stay resumable.
- **Cancelling:** the app sends SIGINT, then SIGTERM after 8 s, then SIGKILL
  after 12 s. On interruption, stop handing out new chunks
  (`shutdown(cancel_futures=True)`), let running chunks finish (a few seconds
  each), save the manifest and exit. It must finish well inside 8 s.
- Still one book at a time across the app; the shared narration lane is
  unchanged.

**Done when:**

- A full book converts at least 1.6× faster than its job-record time.
- Chapter count and chapter times match a serial run of the same text
  within 0.15 s.
- Cancelling mid-book stops within 8 s, and resuming reuses every saved chunk.
- Peak memory is recorded and stays comfortable on a 16 GB Mac.
- Sandbox harness (`scripts/verify-sandbox.sh`) and Xcode tests pass.
- The owner listens to a chapter.

### 2. Phonemize each chunk once

`speech.py`. Low speed value, but it removes repeated work and simplifies step 1.

- `plan_chunks` already phonemizes the final text of every chunk while
  checking its length. Keep that result with the chunk and pass it to
  `create(..., is_phonemes=True)`. Today each chunk is phonemized up to four
  times.
- Because these are the exact phonemes Kokoro would produce itself, speech
  does not change.
- Optional: use a cheap length estimate and run the phonemizer only when a
  chunk is near the 510-phoneme limit.

**Done when:** the phonemes passed to Kokoro equal the phonemes it would have
produced, for every chunk of one whole book.

### 3. Use performance cores for samples and single runs — about 25% faster

`speech.py`. When not running in parallel (Listen to a Sample, short texts),
set `intra_op_num_threads` to the performance-core count and
`inter_op_num_threads=1`. Today ONNX Runtime also spreads work onto the
efficiency cores.

### 4. Remove the big temporary WAV

`pipeline.py` lines 280–291. Today all chunks are joined into one
`assembled.wav` (about 2 GB for a 12-hour book), and FFmpeg then reads it
again.

- Feed the chunk list (FFmpeg's `concat` input) straight into the AAC encode,
  in one FFmpeg run.
- Take the expected length from the chunk frame counts already in the
  manifest. The existing duration, chapter and full-decode checks on the
  final M4B stay.
- This saves about 2 GB of disk writes and a few seconds per book.

### 5. Small engine tidy-ups

- Hash each new chunk from memory instead of reading the file back
  (`pipeline.py` line 268).
- Remove the second `read_wav_info` on reused chunks (line 235).
- Write the manifest compactly, without indentation (about 3× smaller), or
  move chunk records to an append-only log file. Either keeps crash recovery.

---

## Phase 2: Listening quality (valuable even without speed gains)

### 6. Proper pauses between paragraphs and chapters

**Measured problem:** every chunk join has about 0.3 s of silence (about
0.05 s before speech, about 0.26 s after). That's the same at a paragraph
break as at a **chapter change**. A new chapter starts about 0.3 s after the
last sentence of the previous one, and paragraph breaks inside a chunk are
joined with just a space. Audiobooks normally pause noticeably at both.

- **Chapters:** add about 1.5–2 s of silence between chapters at assembly, and
  include it in the chapter timing so markers start where the new chapter's
  speech begins. Chunk audio is unchanged, so no speech is regenerated and
  saved chunks stay reusable.
- **Paragraphs:** keep paragraph breaks during chunk planning. A chunk ends at
  a paragraph break, or carries a marker there, and about 0.4–0.6 s of
  silence is added at that point. This changes the chunk plan, so bump
  `PIPELINE_VERSION`; existing unfinished jobs restart instead of resuming.
- Make the pause lengths named constants, and offer them as settings later
  only if wanted.

**Done when:** the owner listens to several chapter transitions and paragraph
breaks on one book. Chapter markers land at the start of each chapter's
speech (checked with ffprobe), and duration checks pass.

### 7. Apple's AAC encoder

`scripts/prepare-portable.sh`, `pipeline.py`.

- Build FFmpeg with Apple's AudioToolbox AAC encoder (`aac_at`). Because
  `--disable-autodetect` is set, it has to be enabled explicitly:
  `--enable-audiotoolbox --enable-encoder=aac_at`. Apple's encoder is widely
  rated above FFmpeg's built-in `aac` at low bitrates. At 96 kbps mono speech
  the difference may be small, so a blind listening comparison decides it.
- Also drop `--enable-small` (FFmpeg is currently built for size, not speed).
  The speed effect is small, because encoding is about 2.5% of the time.
- AudioToolbox is a macOS system framework. It needs no new entitlement and
  leaves the LGPL build terms unchanged. Update `NATIVE-DEPENDENCIES.md` and
  `SOURCE-REBUILD.md` with the new configure line.
- Keep 96 kbps unless the listening test shows a reason to change.

**Done when:** a blind A/B comparison of the same chapter (`aac` vs `aac_at`)
is done. The M4B passes probe, decode and chapter checks, the native-library
audit and the sandbox harness.

---

## Phase 3: App reliability and feel (Swift)

### 8. Small app changes

1. **Keep the Mac awake during manual conversions.** Today only automatic
   jobs do this (`WatchFolderService.swift` line 289). A manual whole-book run
   can stall if the Mac idles to sleep. Wrap the manual conversion in
   `BookVoicedModel.convert(to:epub:overwrite:)` with the same
   `beginActivity([.userInitiated, .idleSystemSleepDisabled])`. This is the
   most important of these.
2. **Show time remaining and speed** next to elapsed time in `StatusView`,
   from progress events (chunks done, seconds of audio done). Use
   hours:minutes:seconds; the current minutes:seconds format reads oddly past
   an hour.
3. **Faster sample previews:** keep one engine helper warm for inspect and
   preview instead of starting a fresh helper (Python plus the 325 MB model)
   for every sample. This needs a small request/response mode in `cli.py`.
4. **Save step:** copy the verified M4B with `FileManager` inside the existing
   file coordination instead of loading it into memory as `Data`
   (`EngineConfiguration.swift` line 89).
5. Build the joined "All" text only when that view is first shown
   (`BookVoicedModel.swift` line 470).

---

## Phase 4: GPU narration (done)

### 9. MLX on the GPU

Implemented as the default engine (see Status and `Engine/README.md`). Still to
verify: the production sandbox harness with a signing identity, a clean
Apple Silicon Mac at the macOS 15.6 minimum, an 8 GB Mac's memory headroom
(GPU peak 3.7 GB), and older/smaller GPUs' speed.

---

## Order and approval

1. Steps 1–3 together (one engine change, one test cycle), plus step 8.1.
2. Step 6, then step 7 (each needs a listening check by the owner).
3. Steps 4, 5 and 8.2–8.5.
4. Step 9 is done; its remaining verification is listed under Phase 4.

General rules for every step:

- Each step keeps App Sandbox, the narrow entitlements and the helper
  inheritance. It also keeps resumable chunks, safe cancelling and publishing
  only verified M4Bs.
- After each engine change, rebuild the frozen engine and run
  `scripts/verify-frozen-sources.py`, the Xcode tests, the
  `Engine/tests/verify_resume.py` check and the production sandbox harness.
- A passing build is not acceptance. Record the measured speed on a real book
  and the owner's listening result.
