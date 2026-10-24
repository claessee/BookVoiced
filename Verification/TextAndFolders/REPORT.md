# BookVoiced text and automatic narration verification

Date: 2026-10-24

## Delivered behavior

- Manual EPUB and `.txt` import, native Open With handling, and a titled paste/type editor.
- UTF-8 and BOM-marked UTF-16 input, preserving Unicode and paragraphs. Text files produce one chapter named from the filename.
- The canonical converter in `/Users/macmini2/Scripts/epub-to-m4b` now accepts text using its existing speech, recovery, packaging, and full-decode verification pipeline.
- A serial automatic queue with immutable input snapshots, stable-file checks, iCloud download/conflict handling, persistent source-version identities, and saved voice/pace settings.
- Automatic output collision numbering and no implicit replacement. Failed publication keeps verified audio and retries saving without synthesis.
- A menu-bar app with no Dock icon. The first launch opens setup; later launches stay in the background. Window closing preserves the process. Reopening and document events explicitly show the workspace.
- A native Launch at Login toggle using `SMAppService.mainApp`.
- File menu commands observe engine state directly, so Open and Paste become available after connecting.
- PDF support remains deferred.

## Automated evidence

- `scripts/test-text-input.py`: 3 adapter tests passed, covering UTF-8, UTF-8 BOM, UTF-16 BOM, Unicode, paragraphs, filename whitespace, empty input, binary data, and invalid encoding.
- `Tests-final.xcresult` / `tests-final.log`: 16 native tests executed, 15 passed, one expected skip, zero failures. The skip is the existing negative sandbox check because Xcode injects a broad read exception into its XCTest host.
- `WindowLifecycle.xcresult` / `window-lifecycle.log`: the added native workspace close/reopen/document-handler test passed.
- Real local narration passed for EPUB, pasted text, watched text, preserved output collisions, and publication failure followed by a retry without re-synthesis.
- The independently signed harness passed app/helper denial of an unselected EPUB, bundled preview/playback, conversion, refused overwrite, confirmed replacement, and cancellation. `harness.log` and `audit-harness.json` record the result outside XCTest.
- `build-release-final.log`: Release build succeeded. `audit-release-final.json`: four executable helpers/main app checked, no sandbox/signature problems. The main app has App Sandbox, user-selected read/write access, and app-scoped bookmarks; helpers retain sandbox inheritance.

## Live desktop evidence

- Finder Open With imported `UI/Manual text.txt`; the complete two-paragraph text appeared in BookVoiced.
- The final Release File menu exposes enabled Open EPUB or Text and Paste Text commands after the engine connects.
- The native paste editor accepted a title and two paragraphs, then displayed all 99 characters in the narration inspector.
- Native folder pickers retained access to the isolated workspace inbox and output folders.
- After closing the workspace, automatic conversion produced `UI/Audio/Background note.m4b`: AAC, 8.170 seconds, named chapter, source preserved, independent full decode passed.
- After quitting and launching the Release app, saved folder access worked without reselecting folders. `After relaunch.txt` became `After relaunch.m4b`; the prior file was not duplicated. Independent full decode passed.
- The Release app was then configured through native folder pickers for the new, initially empty iCloud folders below. The monitor switch is on; the Launch BookVoiced at login checkbox reports enabled.
- With the workspace closed, `BookVoiced welcome.txt` became `BookVoiced welcome.m4b` in the iCloud audio folder: AAC, one named chapter, 16.649 seconds, 206,505 bytes, independent full decode passed. `icloud-live.json` and `icloud-ffprobe.json` contain the file evidence.
- Foundation reports the welcome M4B is an iCloud item, fully uploaded, with no upload error (`icloud-upload.json`).
- After the final Release restart, both iCloud folder paths, enabled monitoring, enabled launch at login, and three completed history rows were retained. The welcome source remained a single completed job. The workspace was closed at handoff, leaving the menu-bar process running.

## Active configuration

- Inbox: `/Users/macmini2/Library/Mobile Documents/com~apple~CloudDocs/BookVoiced/Inbox`
- Audio: `/Users/macmini2/Library/Mobile Documents/com~apple~CloudDocs/BookVoiced/Audio`
- Voice: George (`bm_george`), 1.0×.
- Monitoring enabled; launch at login enabled.
- Running app: `/Users/macmini2/Scripts/Codex-files/BookVoiced/build/DerivedData/Build/Products/Release/BookVoiced.app`.

## Evidence limits

The source sample was written on this Mac into the selected iCloud Drive inbox. Saving a new file from the iPhone and importing/playing the result in BookPlayer have not been physically exercised. Login-item registration reports enabled; an actual logout/login cycle has not been performed. The build is locally signed for this Mac; this work does not constitute a public distribution, notarization, or App Store submission.
