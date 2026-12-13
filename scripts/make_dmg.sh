#!/bin/zsh
# Pravi instalacioni DMG: MacRDP.app + prečica na Applications (prevuci-i-pusti), pozadina sa strelicom,
# ikonica diska, i PDF "Uputstvo" i "Licence" koji se otvaraju direktno iz DMG-a.
#
#   ./scripts/make_dmg.sh                    # iz dist/MacRDP.app → dist/MacRDP-<verzija>.dmg
#   ./scripts/make_dmg.sh putanja/MacRDP.app
#
# Napomena: raspored ikonica podešava Finder preko AppleScript-a; macOS prvi put pita za dozvolu
# ("… želi da upravlja Finder-om") — dozvoli. Bez nje DMG radi, samo bez rasporeda i pozadine.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="${1:-dist/MacRDP.app}"
[ -d "$APP" ] || { echo "GREŠKA: nema $APP (pokreni ./build.sh)"; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
VOL="MacRDP $VERSION"
OUT="dist/MacRDP-$VERSION.dmg"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/macrdp-dmg.XXXXXX")
MNT=""
trap '[ -n "$MNT" ] && hdiutil detach "$MNT" -force >/dev/null 2>&1; rm -rf "$WORK"; true' EXIT

DOC_GUIDE="Uputstvo – Instructions.pdf"
DOC_LIC="Licence – Licenses.pdf"

echo "==> [1/5] Uputstvo i licence (PDF)"
python3 scripts/make_docs.py "$WORK/docs" "$VERSION" >/dev/null
swift scripts/dmg_assets.swift pdf "$WORK/docs/uputstvo.html" "$WORK/guide.pdf"
swift scripts/dmg_assets.swift pdf "$WORK/docs/licence.html" "$WORK/licenses.pdf"

mkdir -p dist/docs && cp "$WORK/guide.pdf" dist/docs/uputstvo.pdf && cp "$WORK/licenses.pdf" dist/docs/licence.pdf

echo "==> [2/5] Pozadina"
swift scripts/dmg_assets.swift background "$WORK/bg.png" 1
swift scripts/dmg_assets.swift background "$WORK/bg@2x.png" 2
tiffutil -cathidpicheck "$WORK/bg.png" "$WORK/bg@2x.png" -out "$WORK/bg.tiff" >/dev/null 2>&1

echo "==> [3/5] Sadržaj diska"
S="$WORK/stage"
mkdir -p "$S/.background"
ditto "$APP" "$S/MacRDP.app"
ln -s /Applications "$S/Applications"
cp "$WORK/guide.pdf" "$S/$DOC_GUIDE"
cp "$WORK/licenses.pdf" "$S/$DOC_LIC"
cp "$WORK/bg.tiff" "$S/.background/bg.tiff"
cp Resources/AppIcon.icns "$S/.VolumeIcon.icns"
SIZE_MB=$(( $(du -sm "$S" | cut -f1) + 40 ))
hdiutil create -quiet -srcfolder "$S" -volname "$VOL" -fs HFS+ -format UDRW -size ${SIZE_MB}m "$WORK/rw.dmg"

echo "==> [4/5] Raspored prozora"
# Finder vidi samo diskove montirane u /Volumes
MNT=$(hdiutil attach -readwrite -noverify -noautoopen "$WORK/rw.dmg" | awk -F'\t' '/\/Volumes\//{print $NF; exit}')
[ -d "$MNT" ] || { echo "GREŠKA: montiranje nije uspelo"; exit 1; }
SetFile -a C "$MNT"                                   # prikaži .VolumeIcon.icns kao ikonicu diska
SetFile -a V "$MNT/.background" "$MNT/.VolumeIcon.icns" 2>/dev/null || true
# Finder vidi disk po imenu; pronađi tačno ime pod kojim je montiran
DISK=$(basename "$MNT")
if ! osascript <<OSA
tell application "Finder"
  tell disk "$DISK"
    open
    set w to container window
    set current view of w to icon view
    set toolbar visible of w to false
    set statusbar visible of w to false
    set sidebar width of w to 0
    set bounds of w to {200, 120, 860, 562}
    set o to icon view options of w
    set arrangement of o to not arranged
    set icon size of o to 112
    set text size of o to 13
    set background picture of o to file ".background:bg.tiff"
    set position of item "MacRDP.app" of w to {170, 185}
    set position of item "Applications" of w to {490, 185}
    set position of item "$DOC_GUIDE" of w to {255, 360}
    set position of item "$DOC_LIC" of w to {405, 360}
    update without registering applications
    delay 1
    close
    open
    delay 1
    close
  end tell
end tell
OSA
then
  echo "UPOZORENJE: Finder nije dozvolio podešavanje rasporeda (Podešavanja sistema → Privatnost → Automatizacija)."
fi
chmod -Rf go-w "$MNT" 2>/dev/null || true
sync
hdiutil detach -quiet "$MNT" || { sleep 2; hdiutil detach -force "$MNT"; }
MNT=""

echo "==> [5/5] Kompresija"
rm -f "$OUT"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$OUT"
swift scripts/dmg_assets.swift seticon "$OUT" Resources/AppIcon.icns || true
hdiutil verify -quiet "$OUT"
echo "Gotovo: $OUT ($(du -h "$OUT" | cut -f1))"
