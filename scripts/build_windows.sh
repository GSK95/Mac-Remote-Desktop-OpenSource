#!/bin/bash
# Builds MacRDP Host for Windows (x64 + ARM64) from this Mac with Go.
#   ./scripts/build_windows.sh            → dist/windows/MacRDP-Host-<ver>-windows.zip
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
VER="$(cat windows/VERSION)"
OUT="$ROOT/dist/windows"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"; rm -f "$ROOT"/windows/rsrc_windows_*.syso' EXIT

command -v go >/dev/null || { echo "Go nije instaliran (brew install go)"; exit 1; }

# Ikonica iz Mac ikonice (PNG unutar .ico resursa)
SRC="$ROOT/Resources/AppIcon.iconset/icon_256x256.png"
ICONS=()
for s in 16 20 24 32 40 48 64 256; do
  sips -s format png -z $s $s "$SRC" --out "$TMP/icon$s.png" >/dev/null
  ICONS+=("$TMP/icon$s.png")
done

rm -rf "$OUT"; mkdir -p "$OUT"
cd "$ROOT/windows"
GOOS= GOARCH= go run ./tools/winres -arch amd64 -version "$VER" -out rsrc_windows_amd64.syso "${ICONS[@]}"
GOOS= GOARCH= go run ./tools/winres -arch arm64 -version "$VER" -out rsrc_windows_arm64.syso "${ICONS[@]}"

LDFLAGS="-H=windowsgui -s -w -X main.version=$VER"
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go vet .
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags "$LDFLAGS" -o "$OUT/MacRDP-Host.exe" .
GOOS=windows GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags "$LDFLAGS" -o "$OUT/MacRDP-Host-ARM64.exe" .

cp "$ROOT/windows/README.txt" "$OUT/README.txt"
(cd "$OUT" && zip -q -9 "MacRDP-Host-$VER-windows.zip" MacRDP-Host.exe MacRDP-Host-ARM64.exe README.txt)
cd "$OUT" && shasum -a 256 MacRDP-Host.exe MacRDP-Host-ARM64.exe "MacRDP-Host-$VER-windows.zip"
ls -l "$OUT"
