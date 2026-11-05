# Free GitHub release of BookVoiced

Decision: 25 October 2026. Distribute free through GitHub Releases, preserving the existing application and dependencies. Apple Silicon, macOS 15.6 or later. The repository stays private until Claes approves a public destination.

## Current handoff — 29 October 2026

The working release candidate is
`dist/BookVoiced-20261029-175901-prepare.X3R3U7/`. Its current installer is
`BookVoiced-arm64-signed-sign.H4k6wP.dmg`. The app and installer are Developer ID
signed; the app has not been uploaded to Apple for notarization. The `BookVoiced-notary`
Keychain profile was previously reported configured. The original app, integration
code and separate converter are licensed AGPL-3.0-or-later, as Claes approved.

The signed installer's app contains the final legal notice and licence/attribution
files. Claes confirmed that **Licences and Sources** opens the bundled README.txt.
The app-source snapshot matched the working source when prepared. The text-input
checks passed, and the native suite ran 21 tests with one expected skip and no
failures. Commit `aacfc8f` was pushed to private GitHub `main`. Matching converter
and dependency source archives remain local release assets; the app repository
does not back up the separate converter project.

Claes identifies two remaining steps before proceeding to release:

1. Authorize the specific Apple notarization upload; then submit, staple and verify
   the exact candidate as described below. No upload is authorized by this handoff.
2. Test the app a couple of times until satisfied it works, including actual
   narration and listening. Record what was tested; another-Mac, offline and phone
   playback acceptance have not yet been established.

The repository remains private. Publishing the notarized installer and matching
source assets and changing repository visibility are separate actions that have not
been approved or performed. The intended public destination, once approved, is
`https://github.com/claessee/BookVoiced/releases`.

## Responsibilities

| Owner | Work |
| --- | --- |
| Codex independently | Collect dependency licences and matching sources; prepare app, source archives, notices, checksums and release notes locally; configure and test build, signing, packaging and verification scripts. |
| Claes with ChatGPT | Confirm Developer Program membership/team; create/import Developer ID Application certificate and private key; configure Xcode and notarization credentials in Keychain; perform clean-Mac and listening acceptance. |
| Claes, explicit approval | Authorize the specific Apple upload; approve final assets, public location and publication. |

Preparation commands do not publish, change visibility, grant a licence or submit to Apple. Signing contacts Apple's timestamp service but does not upload the app for notarization.

## 1. Prepare locally

With the existing portable runtime and frozen engine prepared:

```sh
scripts/release.sh prepare
```

Creates a unique candidate directory under `dist/`: app, private test DMG, separate app/converter/dependency source archives, notices, SHA256SUMS, manifest and draft release notes. Reuses the prepared engine; no dependency reinstall or runtime rebuild. Previous installers remain. PREPARATION.json records pending gates. Source archives are local preparation copies; public distribution remains unapproved.

If starting without a runtime, run `scripts/prepare-portable.sh`, `scripts/build-native-libraries.sh`, and `scripts/build-engine.sh` once. These build the existing pinned dependencies. The converter remains external and its generated source archive stays ignored. See [SOURCE-REBUILD.md](SOURCE-REBUILD.md) and [COMPLIANCE.md](COMPLIANCE.md).

## 2. Apple account setup — Claes with ChatGPT

1. Sign in to the Apple Developer Program account. Confirm active membership, agreements and team. The Account Holder can create a local Developer ID certificate.
2. **Xcode → Settings → Accounts → select team → Manage Certificates → + → Developer ID Application**. This drag-to-Applications DMG does not need a Developer ID Installer certificate (that is for PKGs).
3. If Xcode cannot create it, use [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/certificates/list): create a CSR in Keychain Access on this Mac, choose Developer ID Application, upload the CSR, download and double-click the `.cer`. In Keychain Access → My Certificates, expand the certificate and confirm its private key exists. Reusing another Mac's identity requires its private key too, normally a securely transferred password-protected `.p12`. Keep private keys and passwords out of chat, Git and release assets.
4. Open Xcode once, accept required components/agreements, then check:

   ```sh
   xcodebuild -version
   xcode-select -p
   xcrun --find notarytool
   security find-identity -v -p codesigning
   ```

   Select Xcode in **Settings → Locations → Command Line Tools** if necessary, or `sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer`. Copy the exact `Developer ID Application: … (TEAMID)` identity. Normal Run/Test keeps its development configuration; release tooling explicitly re-signs a separate candidate. The app's current sandbox/file-selection entitlements do not require an App Store profile.
5. At [account.apple.com](https://account.apple.com), under Sign-In and Security, generate an app-specific password using an account with two-factor authentication and access to the selected Developer team. In your own Terminal:

   ```sh
   xcrun notarytool store-credentials BookVoiced-notary
   ```

   Enter the Apple Account email, the **10-character Developer Team ID** from developer.apple.com/account, and app-specific password when prompted. It validates authentication and saves the profile in Keychain; it does not submit an app. The Team ID is not an App Store Connect issuer ID. An existing API-key Keychain profile also works, but creating an API key is unnecessary here.

On 25 October 2026, Xcode 27.1 was selected; normal keychain access showed two Apple Development identities and no Developer ID Application identity. Recheck after setup. Restricted-shell results alone are unreliable.

## 3. Sign locally

```sh
export BOOKVOICED_SIGNING_IDENTITY='Developer ID Application: exact name (TEAMID)'
scripts/release.sh sign /absolute/path/to/dist/candidate
```

Signs every Mach-O library/extension/tool, then framework/helper bundles, then the app, using one identity, hardened runtime and secure timestamps. Preserves App Sandbox and helper inheritance; verifies nested signatures and rejects debug entitlements. No `--deep` signing. Builds a signed DMG without uploading it.

## 4. Licence approval

Claes approved **AGPL-3.0-or-later for the original app, converter and integration code** on 29 October 2026. Retain dependency licences and regenerate the matching source assets for each release.

## 5. Notarize — only after approval of the specific upload

```sh
export BOOKVOICED_NOTARY_PROFILE=BookVoiced-notary
scripts/release.sh notarize /absolute/path/to/dist/candidate --submit-to-apple
```

The extra flag is an operational gate, not a substitute for Claes's approval. Uploads an app ZIP, saves JSON results and full notary logs, requires **Accepted**, staples/validates the app, recreates/signs the DMG, notarizes/staples/validates it, and runs Gatekeeper checks. ZIPs cannot be stapled. Review all notary warnings. Failed submissions stop the script. No GitHub upload is automated.

## 6. Final acceptance and publication approval

Use a numeric GitHub release tag such as `v1.0.0` that matches the app's marketing version. The in-app update check reads the latest public release and compares numeric versions; prerelease tags are not supported. The repository and a release must be public for unauthenticated checks to work.

Complete [ACCEPTANCE.md](ACCEPTANCE.md) on the exact signed candidate. Test another Apple Silicon Mac, ideally macOS 15.6, without Python/Homebrew and offline. Download via a browser so Gatekeeper sees quarantine; install and open normally. Do not disable Gatekeeper or strip quarantine to claim acceptance. Verify manual and watched-folder work, chapters/artwork, cancellation/recovery and actual M4B listening/player import.

After all gates, publish the notarized DMG, app source, converter source, dependency sources/notices and SHA256SUMS **together on the same GitHub Release**, with clear free source links. GitHub's automatic repository ZIP omits the external converter and collected dependencies. Keep version-matched assets available; a floating branch is insufficient. Check asset size limits before upload. Public downloads from a private repository are unavailable to unauthenticated users: Claes must approve a public repository or a separate public distribution repository.

[Apple: Developer ID certificates](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) · [Apple: custom notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
