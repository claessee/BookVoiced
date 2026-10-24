# BookVoiced distribution

Claes will perform distribution signing and notarization. The scripts and account setup below are a handoff for those steps.

BookVoiced targets macOS 15.6 or later on Apple Silicon. Its drag-to-Applications installer needs no administrator account, Python installation, Homebrew, or online narration service. macOS still presents its standard first-open and protected-folder permission prompts where applicable.

## Developer ID setup

The current keychain contains Apple Development identities, but no Developer ID Application identity was found on 2026-09-30. Development certificates cannot replace Developer ID for distribution outside the App Store.

1. In Xcode, open **Settings → Accounts**, select the enrolled Apple Developer team, then **Manage Certificates**. Create a **Developer ID Application** certificate. If your role cannot create it, the team’s Account Holder must create it. An existing certificate can also be imported with its private key into the login keychain.
2. In your own Terminal, run `security find-identity -v -p codesigning` and copy the exact `Developer ID Application: …` identity.
3. Store notarization credentials interactively:

   ```sh
   xcrun notarytool store-credentials BookVoiced-notary
   ```

   This prompts for the Apple ID, team ID, and app-specific password and saves them in Keychain. Do not place the password in this repository or in chat. API-key notarization is also supported by notarytool if that is your preferred account setup.
4. Set the two nonsecret environment values and run the release:

   ```sh
   export BOOKVOICED_SIGNING_IDENTITY='the exact Developer ID Application identity from step 2'
   export BOOKVOICED_NOTARY_PROFILE=BookVoiced-notary
   scripts/release.sh
   ```

The script builds the portable engine and app, audits every native binary, signs libraries and helpers before the main app with hardened runtime and a secure timestamp, notarizes the app, staples its ticket, builds and signs the DMG, notarizes and staples the DMG, then runs Gatekeeper checks. It stops on any failure. Output has a unique filename and SHA-256 sidecar in `dist/`; existing installers are retained.

[Apple: Developer ID certificates](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) · [Apple: notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## Source and notices

EbookLib is AGPL and phonemizer/eSpeak are GPL. Public packaging requires an explicit choice to distribute the converter source under compatible terms. `scripts/release.sh` requires `Distribution/Notices/ENGINE-LICENSE.txt`; `scripts/prepare-notices.sh` creates it only when the owner’s approval is recorded in `Distribution/engine-license-approval.md`.

The dependency notices and corresponding speech and FFmpeg sources are included with the installer. Native rebuilding uses `scripts/build-native-libraries.sh`; the only eSpeak changes are a larger `N_PATH_HOME` and disabling the unused automatic Sonic download. libsndfile’s optional external codecs are disabled. The Swift UI’s source licensing is a separate decision; these scripts do not assign it an open-source license.

## Final acceptance on another Mac

Run the signed installer on an Apple Silicon Mac running macOS 15.6, with no Python or Homebrew installed and networking disabled. Open an EPUB, preview a voice, convert it with chapters and a cover, cancel/resume a conversion, and confirm the saved M4B plays. Local build and binary audits cannot substitute for this OS-specific check.
