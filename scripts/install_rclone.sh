#!/bin/zsh
# Instalira zvanični rclone binarni paket (bez kompajliranja) u ~/.local/macrdp/bin.
set -euo pipefail
PREFIX="${MACRDP_PREFIX:-$HOME/.local/macrdp}"
WORK="${MACRDP_WORK:-$HOME/Library/Caches/MacRDP/build}"
ARCH=$(uname -m); [ "$ARCH" = x86_64 ] && ARCH=amd64
mkdir -p "$PREFIX/bin" "$WORK/src"

echo "==> [1/3] Preuzimam listu verzija"
VER=$(curl -fsSL https://downloads.rclone.org/version.txt | sed 's/rclone //' | tr -d '[:space:]')
FILE="rclone-$VER-osx-$ARCH.zip"
curl -fsSL -o "$WORK/src/rclone-SHA256SUMS" "https://downloads.rclone.org/$VER/SHA256SUMS"

echo "==> [2/3] Preuzimam $FILE"
curl -fL --retry 3 --progress-bar -o "$WORK/src/$FILE" "https://downloads.rclone.org/$VER/$FILE"
want=$(grep " $FILE\$" "$WORK/src/rclone-SHA256SUMS" | cut -d' ' -f1)
got=$(shasum -a 256 "$WORK/src/$FILE" | cut -d' ' -f1)
[ -n "$want" ] && [ "$want" = "$got" ] || { echo "GREŠKA: SHA-256 se ne poklapa"; exit 1; }

echo "==> [3/3] Instaliram"
rm -rf "$WORK/rclone"; mkdir -p "$WORK/rclone"
unzip -q "$WORK/src/$FILE" -d "$WORK/rclone"
cp "$WORK"/rclone/*/rclone "$PREFIX/bin/rclone"
chmod +x "$PREFIX/bin/rclone"
xattr -d com.apple.quarantine "$PREFIX/bin/rclone" 2>/dev/null || true
"$PREFIX/bin/rclone" version | head -1
echo "MACRDP_RCLONE_OK $PREFIX/bin/rclone"
