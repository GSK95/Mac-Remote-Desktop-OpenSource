#!/bin/zsh
# Objavljuje novu verziju MacRDP-a na Hostinger server preko FTP(S)-a.
#
#   ./scripts/publish_update.sh "Šta je novo u ovoj verziji"      # build + objava
#   ./scripts/publish_update.sh --no-build "Beleške"               # objavi postojeći dist/MacRDP.app
#   ./scripts/publish_update.sh --critical "Beleške"               # obavezno ažuriranje (ne može da se preskoči)
#   ./scripts/publish_update.sh --dry-run "Beleške"                # sve osim slanja na server
#   (paket i update.json su uvek i u dist/update/ — mogu se ručno prevući u hPanel → File Manager)
#
# Pre prve objave: povećaj broj u VERSION fajlu i napravi scripts/update_server.conf
# (vidi scripts/update_server.conf.example). Lozinka za FTP se čuva u Keychain-u.
set -euo pipefail
cd "$(dirname "$0")/.."

BUILD=1; CRITICAL=false; DRY=0
while [[ $# -gt 0 && "$1" == --* ]]; do
  case "$1" in
    --no-build) BUILD=0 ;;
    --critical) CRITICAL=true ;;
    --dry-run) DRY=1 ;;
    *) echo "Nepoznata opcija $1"; exit 2 ;;
  esac
  shift
done
NOTES="${1:-}"

[ -f scripts/update_server.conf ] || { echo "GREŠKA: nema scripts/update_server.conf (kopiraj .example i popuni)"; exit 1; }
source scripts/update_server.conf
: "${FTP_HOST:?}" "${FTP_USER:?}" "${FTP_DIR:?}" "${PUBLIC_URL:?}"
FTP_TLS="${FTP_TLS:-1}"
[[ "$PUBLIC_URL" == https://* ]] || { echo "GREŠKA: PUBLIC_URL mora da počinje sa https://"; exit 1; }
[ -f ~/.macrdp/update_signing.key ] || { echo "GREŠKA: nema ključa za potpis — pokreni: swift scripts/update_keygen.swift"; exit 1; }

if [ $BUILD = 1 ]; then ./build.sh; fi
APP=dist/MacRDP.app
PL="$APP/Contents/Info.plist"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PL")
BUILDNO=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PL")
MINSYS=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$PL")
FEED=$(/usr/libexec/PlistBuddy -c "Print :MRUF" "$PL" 2>/dev/null | python3 -c 'import sys,base64;k=b"mR\x9bq7Zc\x04\xe1T";d=base64.b64decode(sys.stdin.read().strip() or "");print(bytes(c^k[i%len(k)] for i,c in enumerate(d)).decode())' 2>/dev/null || true)
[ "$FEED" = "${PUBLIC_URL%/}/update.json" ] || echo "UPOZORENJE: aplikacija ima ugrađenu adresu '$FEED' (očekivano ${PUBLIC_URL%/}/update.json) — pokreni bez --no-build."
codesign --verify --deep --strict "$APP"

ZIPNAME="MacRDP-$VERSION-$BUILDNO.zip"
OUT=dist/update
rm -rf "$OUT"; mkdir -p "$OUT"
ZIP="$OUT/$ZIPNAME"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
SIZE=$(stat -f %z "$ZIP")
SIG=$(swift scripts/sign_update.swift "$VERSION" "$BUILDNO" "$SHA")

python3 - "$VERSION" "$BUILDNO" "${PUBLIC_URL%/}/$ZIPNAME" "$SHA" "$SIZE" "$SIG" "$NOTES" "$MINSYS" "$CRITICAL" > "$OUT/update.json" <<'PY'
import json, sys, datetime
v, b, url, sha, size, sig, notes, minsys, crit = sys.argv[1:]
print(json.dumps({"version": v, "build": int(b), "url": url, "sha256": sha, "size": int(size),
                  "signature": sig, "notes": notes, "minimumSystemVersion": minsys,
                  "date": datetime.date.today().isoformat(), "critical": crit == "true"},
                 ensure_ascii=False, indent=2))
PY
echo "Paket:   $ZIP ($SIZE B)"
echo "SHA-256: $SHA"
cat "$OUT/update.json"

if [ $DRY = 1 ]; then echo "--dry-run: ništa nije poslato. Fajlovi za ručni upload: $OUT/"; exit 0; fi

# Lozinka iz Keychain-a (pita se samo prvi put)
KC_SERVICE="MacRDP-publish-ftp"
PASS=$(security find-generic-password -s "$KC_SERVICE" -a "$FTP_USER" -w 2>/dev/null || true)
# Ako je FTP montiran u Finder-u sa „Zapamti lozinku“, macOS je već čuva (pitaće za dozvolu pristupa Keychain-u)
[ -z "$PASS" ] && PASS=$(security find-internet-password -s "$FTP_HOST" -a "$FTP_USER" -w 2>/dev/null || true)
if [ -z "$PASS" ]; then
  read -rs "PASS?FTP lozinka za $FTP_USER@$FTP_HOST: "; echo
  security add-generic-password -U -s "$KC_SERVICE" -a "$FTP_USER" -w "$PASS"
fi
# Kredencijali idu kroz privremeni netrc (ne vide se u listi procesa)
NETRC=$(mktemp)
trap 'rm -f "$NETRC"' EXIT
chmod 600 "$NETRC"
# Hostinger-ov FTP sertifikat glasi na *.hstgr.io: ako je FTP_TLS_NAME zadat, URL koristi to ime (TLS provera prolazi),
# a --connect-to šalje vezu na stvarni FTP_HOST.
URL_HOST="$FTP_HOST"; TLS=()
if [ "$FTP_TLS" = 1 ]; then
  TLS=(--ssl-reqd)
  if [ -n "${FTP_TLS_NAME:-}" ]; then URL_HOST="$FTP_TLS_NAME"; TLS+=(--connect-to "$FTP_TLS_NAME:21:$FTP_HOST:21"); fi
fi
printf 'machine %s login %s password %s\n' "$URL_HOST" "$FTP_USER" "$PASS" > "$NETRC"
BASE="ftp://$URL_HOST/${FTP_DIR#/}"; BASE="${BASE%/}"

up() { # lokalni fajl, ime na serveru
  curl -fS --retry 3 "${TLS[@]}" --netrc-file "$NETRC" --ftp-create-dirs -T "$1" "$BASE/$2"
}
echo "Šaljem paket…"
up "$ZIP" "$ZIPNAME"
# update.json ide POSLEDNJI, preko privremenog imena, da klijenti nikad ne vide pola fajla ili link ka nepostojećem paketu
echo "Šaljem update.json…"
up "$OUT/update.json" "update.json.tmp"
curl -fsS "${TLS[@]}" --netrc-file "$NETRC" "$BASE/" -Q "-RNFR update.json.tmp" -Q "-RNTO update.json" -o /dev/null \
  || { echo "Preimenovanje nije uspelo, šaljem direktno"; up "$OUT/update.json" "update.json"; }

echo "Provera sa javne adrese…"
LIVE=$(curl -fsSL -H 'Cache-Control: no-cache' "${PUBLIC_URL%/}/update.json?t=$(date +%s)" || true)
if echo "$LIVE" | grep -q "\"build\": $BUILDNO"; then
  echo "Objavljeno: MacRDP $VERSION ($BUILDNO) → ${PUBLIC_URL%/}/update.json"
else
  echo "UPOZORENJE: javna adresa još ne vraća novu verziju (keš ili pogrešan FTP_DIR/PUBLIC_URL)."
fi
