#!/bin/sh
set -eu
# Build-time path is configurable; no developer path is embedded in the app.
SOURCE="${BOOKVOICED_BACKEND_ROOT}/src/epub_to_m4b"
DESTINATION="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/Converter/epub_to_m4b"
if [ ! -f "$SOURCE/cli.py" ]; then
    echo "error: Engine source missing at $SOURCE (BOOKVOICED_BACKEND_ROOT defaults to \$SRCROOT/Engine)."
    exit 1
fi
mkdir -p "$DESTINATION"
/usr/bin/rsync -a --delete --exclude __pycache__ --exclude '*.pyc' "$SOURCE/" "$DESTINATION/"
FIXTURES="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/TestFixtures"
if [ "${CONFIGURATION}" = Debug ]; then
    mkdir -p "$FIXTURES"
    "$SRCROOT/build/portable/python/bin/python3" "$SRCROOT/scripts/create-portable-fixture.py"
    cp "$SRCROOT/build/portable/covered-fixture.epub" "$FIXTURES/"
else
    rm -rf "$FIXTURES"
fi
if [ "${BOOKVOICED_BUNDLE_ENGINE:-NO}" = YES ]; then
    PROJECT="$SRCROOT"
    CONTENTS="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}"
    [ -x "$PROJECT/build/engine-dist/BookVoicedEngine.app/Contents/MacOS/bookvoiced-engine" ] || { echo 'error: Build the portable engine first.'; exit 1; }
    [ -x "$PROJECT/build/portable/ffmpeg-install/bin/ffmpeg" ] || { echo 'error: Prepare portable FFmpeg first.'; exit 1; }
    # Replace the models folder so files dropped from the app do not linger in incremental builds.
    rm -rf "$CONTENTS/Resources/Models"
    mkdir -p "$CONTENTS/Helpers" "$CONTENTS/MacOS/Tools" "$CONTENTS/Resources/Models"
    /usr/bin/rsync -a --delete "$PROJECT/build/engine-dist/BookVoicedEngine.app/" "$CONTENTS/Helpers/BookVoicedEngine.app/"
    cp "$PROJECT/build/portable/ffmpeg-install/bin/ffmpeg" "$PROJECT/build/portable/ffmpeg-install/bin/ffprobe" "$CONTENTS/MacOS/Tools/"
    cp -f "$BOOKVOICED_BACKEND_ROOT/models/voices-v1.0.bin" "$BOOKVOICED_BACKEND_ROOT/models/verified-models.json" \
        "$BOOKVOICED_BACKEND_ROOT/models/kokoro-v1_0-mlx.safetensors" "$BOOKVOICED_BACKEND_ROOT/models/kokoro-v1_0-mlx-config.json" "$CONTENTS/Resources/Models/"
    [ -f "$PROJECT/Distribution/Notices/README.txt" ] || { echo "error: Prepare the distribution notices first."; exit 1; }
    cmp -s "$PROJECT/Distribution/THIRD-PARTY.txt" "$PROJECT/Distribution/Notices/README.txt" || { echo "error: Distribution notices are stale; run scripts/prepare-notices.sh."; exit 1; }
    if [ -d "$PROJECT/Distribution/Notices" ]; then
        # Sources are a separate GitHub Release asset; keep readable notices in-app.
        /usr/bin/rsync -a --delete --exclude Sources --exclude .DS_Store \
            --exclude __pycache__ --exclude '*.pyc' \
            "$PROJECT/Distribution/Notices/" "$CONTENTS/Resources/Notices/"
    fi
    # Xcode signs the containing app after this phase. Nested executable helpers
    # must already carry the sandbox inheritance entitlements with the same identity.
    "$PROJECT/scripts/sign-app.sh" "${TARGET_BUILD_DIR}/${WRAPPER_NAME}" "${EXPANDED_CODE_SIGN_IDENTITY:--}" nested-only
else
    # A development build must not retain a previously copied frozen engine.
    rm -rf "${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Helpers" "${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/MacOS/Tools" "${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Resources/Models" "${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Resources/Notices"
fi
