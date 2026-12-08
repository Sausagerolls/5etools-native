#!/bin/sh
# Copies the 5etools website into the app bundle as "site/".
set -e
SRC="${PROJECT_DIR}/../5etools-src"
DEST="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/site"
if [ ! -f "$SRC/index.html" ]; then
  echo "error: 5etools-src not found at $SRC"
  exit 1
fi
mkdir -p "$DEST"
rsync -a --delete \
  --exclude '.git' --exclude '.github' --exclude 'node' --exclude 'node_modules' \
  --exclude 'test' --exclude 'scss' --exclude 'spellcheck' --exclude '*.zip' \
  --exclude '*.md' --exclude 'Dockerfile' --exclude 'package*.json' \
  --exclude 'eslint.config.mjs' --exclude 'jest.config.json' --exclude 'jsconfig.json' \
  --exclude 'cspell.json' --exclude '.*' \
  "$SRC/" "$DEST/"

# Commit and file hashes, used by the in-app content updater.
/usr/bin/python3 -I "${PROJECT_DIR}/../Shared/make-manifest.py" "$SRC" \
  "${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/content-manifest.json" ""
