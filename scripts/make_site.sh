#!/bin/zsh
# Sastavlja sajt za upload: dist/site/ = site/ + MacRDP.dmg + docs/*.pdf, sa upisanom verzijom i veličinom.
#   ./scripts/make_site.sh            (prvo ./scripts/make_dmg.sh)
#   DOWNLOAD_URL=https://.../MacRDP.dmg ./scripts/make_site.sh
#       → DMG se ne kopira u sajt, dugmad za preuzimanje vode na DOWNLOAD_URL (npr. GitHub Releases)
# Sadržaj dist/site/ se prebacuje u koren domena (npr. public_html/ ili poddomen).
set -euo pipefail
cd "$(dirname "$0")/.."
DMG=$(ls -t dist/MacRDP-*.dmg 2>/dev/null | head -1) || true
[ -n "${DMG:-}" ] || { echo "GREŠKA: nema dist/MacRDP-*.dmg (pokreni ./scripts/make_dmg.sh)"; exit 1; }
[ -f dist/docs/uputstvo.pdf ] || { echo "GREŠKA: nema dist/docs (pokreni ./scripts/make_dmg.sh)"; exit 1; }
VERSION=${${DMG:t:r}#MacRDP-}
OUT=dist/site
rm -rf "$OUT"; mkdir -p "$OUT/docs"
cp -R site/ "$OUT/"
if [ -z "${DOWNLOAD_URL:-}" ]; then cp "$DMG" "$OUT/MacRDP.dmg"; fi
cp dist/docs/uputstvo.pdf dist/docs/licence.pdf "$OUT/docs/"
SIZE_MB=$(( ($(stat -f%z "$DMG") + 524288) / 1048576 ))
[ "$SIZE_MB" -lt 1 ] && SIZE_MB=1
python3 - "$OUT/index.html" "$VERSION" "$SIZE_MB" "${DOWNLOAD_URL:-}" <<'PY'
import sys, re
p, ver, mb, url = sys.argv[1:]
s = open(p, encoding="utf-8").read()
if url:
    s = s.replace('href="MacRDP.dmg" download', 'href="' + url + '"')
s = re.sub(r"(<span data-version>)[^<]*", r"\g<1>" + ver, s)
s = re.sub(r"(<dd data-size>)[^<]*", r"\g<1>" + mb + " MB", s)
open(p, "w", encoding="utf-8").write(s)
PY
if [ -n "${DOWNLOAD_URL:-}" ]; then
  sed -i '' "s#href=\"MacRDP.dmg\" download#href=\"$DOWNLOAD_URL\"#g" "$OUT/uputstvo.html"
fi
echo "Gotovo: $OUT  (MacRDP $VERSION, DMG $SIZE_MB MB)"
ls -R "$OUT"
