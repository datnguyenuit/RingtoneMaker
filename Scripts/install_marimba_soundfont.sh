#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOUNDFONT_DIR="$ROOT_DIR/RingtoneMaker/SoundFonts"
SOUNDFONT_NAME="${SOUNDFONT_NAME:-MuseScore_General.sf2}"
SOUNDFONT_PATH="$SOUNDFONT_DIR/$SOUNDFONT_NAME"
SOUNDFONT_URL="${SOUNDFONT_URL:-https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General.sf2}"

mkdir -p "$SOUNDFONT_DIR"

if [[ -f "$SOUNDFONT_PATH" ]]; then
  echo "SoundFont already installed:"
  echo "$SOUNDFONT_PATH"
  exit 0
fi

echo "Downloading MuseScore_General.sf2..."
echo "Source: $SOUNDFONT_URL"
echo "License: MIT, per MuseScore soundfont documentation."
echo "Size: about 205 MB"

curl -L --fail --continue-at - --progress-bar "$SOUNDFONT_URL" -o "$SOUNDFONT_PATH.tmp"
mv "$SOUNDFONT_PATH.tmp" "$SOUNDFONT_PATH"

echo "Installed:"
echo "$SOUNDFONT_PATH"
echo
echo "If Xcode is already open, reopen the project or clean build once so the synchronized project picks up the new resource."
