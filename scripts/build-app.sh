#!/bin/bash
# Builds FileCue.app into ./build. Needs Xcode 16+ or its Command Line Tools.
#   scripts/build-app.sh            release build for this Mac
#   scripts/build-app.sh universal  release build for Apple silicon and Intel
set -euo pipefail
cd "$(dirname "$0")/.."

ARCH_FLAGS=()
if [[ "${1:-}" == "universal" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

swift build -c release "${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}"
BIN_DIR=$(swift build -c release "${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}" --show-bin-path)

APP=build/FileCue.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/FileCue" "$APP/Contents/MacOS/FileCue"
cp Support/Info.plist "$APP/Contents/Info.plist"

# App icon from the 1024 px master.
ICONSET=$(mktemp -d)/AppIcon.iconset
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size Support/AppIcon-1024.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double Support/AppIcon-1024.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Private AI engine: Ollama's command-line server, MIT licensed, checked against
# the release's published checksums. Set FILECUE_SKIP_AI=1 to leave it out.
OLLAMA_VERSION=${OLLAMA_VERSION:-v0.40.9}
if [[ "${FILECUE_SKIP_AI:-}" != "1" ]]; then
  CACHE=build/cache
  mkdir -p "$CACHE"
  TGZ="$CACHE/ollama-darwin-$OLLAMA_VERSION.tgz"
  RELEASE="https://github.com/ollama/ollama/releases/download/$OLLAMA_VERSION"
  if [[ ! -f "$TGZ" ]]; then
    echo "Downloading Ollama $OLLAMA_VERSION engine…"
    curl -fL --retry 3 -o "$TGZ.part" "$RELEASE/ollama-darwin.tgz"
    curl -fsSL --retry 3 -o "$CACHE/sha256sum-$OLLAMA_VERSION.txt" "$RELEASE/sha256sum.txt"
    expected=$(grep 'ollama-darwin.tgz' "$CACHE/sha256sum-$OLLAMA_VERSION.txt" | awk '{print $1}' | head -1)
    actual=$(shasum -a 256 "$TGZ.part" | awk '{print $1}')
    if [[ -z "$expected" || "$expected" != "$actual" ]]; then
      echo "Ollama download doesn't match its published checksum (expected '$expected', got '$actual')." >&2
      rm -f "$TGZ.part"
      exit 1
    fi
    mv "$TGZ.part" "$TGZ"
    curl -fsSL --retry 3 -o "$CACHE/Ollama-LICENSE-$OLLAMA_VERSION.txt" \
      "https://raw.githubusercontent.com/ollama/ollama/$OLLAMA_VERSION/LICENSE" || true
  fi
  ENGINE="$APP/Contents/Helpers/ollama"
  mkdir -p "$ENGINE"
  tar -xzf "$TGZ" -C "$ENGINE"
  # Put the server at Helpers/ollama/ollama, wherever the archive keeps it.
  if [[ ! -x "$ENGINE/ollama" ]]; then
    found=$(find "$ENGINE" -type f -name ollama -perm -u+x | head -1)
    if [[ -z "$found" ]]; then echo "No ollama executable in the archive." >&2; exit 1; fi
    src_dir=$(dirname "$found")
    if [[ "$src_dir" != "$ENGINE" ]]; then
      mv "$src_dir"/* "$ENGINE"/ 2>/dev/null || true
    fi
  fi
  # Licences are text, not code: keep them in Resources so code signing stays clean.
  LICENSES="$APP/Contents/Resources/Ollama Licenses"
  mkdir -p "$LICENSES"
  cp "$CACHE/Ollama-LICENSE-$OLLAMA_VERSION.txt" "$LICENSES/LICENSE" 2>/dev/null || true
  # Anything that isn't a program or library (licences, notices) goes to Resources.
  find "$ENGINE" -type f | while read -r f; do
    if ! file -b "$f" | grep -q "Mach-O"; then mv "$f" "$LICENSES"/; fi
  done
  echo "Bundled Ollama engine:"
  ls -la "$ENGINE" | head -20
  "$ENGINE/ollama" --version || true
fi

# Ad-hoc signature so macOS will run it locally. Not notarised yet.
# Nested code (the AI engine) keeps Ollama's own signature where it has one.
if ! codesign --force --sign - "$APP"; then
  echo "Signing with nested code failed; signing everything ad hoc instead."
  codesign --force --deep --sign - "$APP"
fi
codesign --verify --verbose=1 "$APP" || true

echo "Built $APP"
