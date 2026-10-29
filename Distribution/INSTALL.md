# Install BookVoiced

Free macOS application for **Apple Silicon, macOS 15.6 or later**.

1. Download the DMG from the same release as these instructions.
2. Open it and drag **BookVoiced** to **Applications**.
3. Open BookVoiced from Applications. Its book icon appears in the menu bar.
4. Choose **Open EPUB or Text…** or **Paste Text…**, review the text, preview a voice, select an output and create an M4B audiobook.

Python, FFmpeg, the local engine and 28 English voices are included. Narration works offline without a narration account or API key. DRM-free EPUBs and plain text are supported. Original input files remain untouched.

For background work choose **Automatic Narration…**, select the text inbox and audio folder, and enable monitoring. The Mac must be awake with BookVoiced running. Closing the workspace keeps monitoring active; Quit stops safely. iCloud uses Apple's ordinary sync and may add delay.

Previews and resumable jobs stay inside the macOS sandbox container:
`~/Library/Containers/studio.klarhet.bookvoiced/Data/Library/Application Support/BookVoiced`.
Choose files/folders through macOS panels. Phone import depends on your audiobook player.

**Preparation builds:** a filename containing `private-test` has not completed Developer ID signing/notarization or public release approval. Do not disable macOS protections to install a preparation build.

Dependency notices are available through **Licences and Sources…** in the menu. Matching app, converter and dependency source archives belong beside the DMG in the same GitHub Release, with their own licence notices.
