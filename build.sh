#!/bin/zsh
# Gradi MacRDP.app (release) u ./dist i opciono ga kopira u /Applications.
# Aplikacija je universal (Apple Silicon + Intel) i nosi ugrađen FreeRDP, pa radi bez ikakve instalacije.
#   ./build.sh                 universal app + ugrađen FreeRDP (ako je napravljen)
#   ./build.sh --install       isto, pa kopira u /Applications
#   ./build.sh --skip-freerdp  bez ugrađenog FreeRDP-a (koristi se instaliran)
#   ./build.sh --native        samo arhitektura ovog Mac-a (brže, za razvoj)
# Ugrađeni FreeRDP se jednom pravi sa: scripts/build_freerdp_universal.sh (traje dugo).
set -e
cd "$(dirname "$0")"

INSTALL=0; SKIP_FREERDP=0; NATIVE=0
for arg in "$@"; do
  case $arg in
    --install) INSTALL=1 ;;
    --skip-freerdp) SKIP_FREERDP=1 ;;
    --native) NATIVE=1 ;;
    *) echo "Nepoznata opcija: $arg"; exit 1 ;;
  esac
done
MIN_MACOS=10.15   # mora da se slaže sa platforms u Package.swift i LSMinimumSystemVersion
FREERDP_PREFIX="${MACRDP_UNIVERSAL_PREFIX:-$HOME/Library/Caches/MacRDP/universal}"

ARCHS=(arm64 x86_64); [ $NATIVE = 1 ] && ARCHS=($(uname -m))
SLICES=()
for a in "${ARCHS[@]}"; do
  echo "==> Swift build ($a)"
  swift build -c release --triple "$a-apple-macosx$MIN_MACOS"
  SLICES+=("$(swift build -c release --triple "$a-apple-macosx$MIN_MACOS" --show-bin-path)/MacRDP")
done
APP=dist/MacRDP.app

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/MacRDP"

# Ikonica
if [ ! -f Resources/AppIcon.icns ]; then
  mkdir -p Resources
  swift scripts/make_icon.swift Resources/AppIcon.iconset
  iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# Prevodi (srpski / engleski)
python3 scripts/gen_strings.py
cp -R Resources/en.lproj Resources/sr.lproj "$APP/Contents/Resources/"

# Skripte za brzu instalaciju FreeRDP-a / rclone-a
mkdir -p "$APP/Contents/Resources/scripts"
cp scripts/build_freerdp.sh scripts/install_rclone.sh "$APP/Contents/Resources/scripts/"
chmod +x "$APP/Contents/Resources/scripts/"*.sh

# Ugrađeni FreeRDP (universal, macOS 10.15+/11+) — aplikacija ga koristi pre bilo kog instaliranog
if [ $SKIP_FREERDP = 0 ]; then
  if [ -x "$FREERDP_PREFIX/bin/sdl-freerdp" ] || [ -x "$FREERDP_PREFIX/bin/sdl-freerdp3" ]; then
    zsh scripts/bundle_freerdp.sh "$APP" "$FREERDP_PREFIX"
  else
    echo "UPOZORENJE: ugrađeni FreeRDP nije napravljen ($FREERDP_PREFIX)."
    echo "            Pokreni scripts/build_freerdp_universal.sh pa ponovo ./build.sh"
  fi
fi

# Verzija (VERSION fajl) i adresa servera za ažuriranja (scripts/update_server.conf)
APP_VERSION=$(tr -d '[:space:]' < VERSION 2>/dev/null || echo 1.0.0)
APP_BUILD=${MACRDP_BUILD:-$(date +%y%m%d%H%M)}
UPDATE_FEED=""
if [ -f scripts/update_server.conf ]; then
  source scripts/update_server.conf
  # Adresa se ne upisuje kao čitljiv tekst (XOR + base64, isti ključ kao FeedCodec u Updater.swift)
  [ -n "${PUBLIC_URL:-}" ] && UPDATE_FEED=$(python3 -c 'import sys,base64;k=b"mR\x9bq7Zc\x04\xe1T";u=sys.argv[1].encode();print(base64.b64encode(bytes(c^k[i%len(k)] for i,c in enumerate(u))).decode())' "${PUBLIC_URL%/}/update.json")
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>MacRDP</string>
  <key>CFBundleDisplayName</key><string>MacRDP</string>
  <key>CFBundleIdentifier</key><string>com.macrdp.app</string>
  <key>CFBundleExecutable</key><string>MacRDP</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$APP_VERSION</string>
  <key>CFBundleVersion</key><string>$APP_BUILD</string>
  <key>MRUF</key><string>$UPDATE_FEED</string>
  <key>LSMinimumSystemVersion</key><string>10.15</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDevelopmentRegion</key><string>sr</string>
  <key>CFBundleLocalizations</key><array><string>sr</string><string>en</string></array>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeExtensions</key><array><string>rdp</string></array>
      <key>CFBundleTypeName</key><string>Remote Desktop fajl</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Alternate</string>
    </dict>
  </array>
</dict>
</plist>
EOF

# Swift Concurrency runtime za macOS 10.15 i 11 (sistem ga ima tek od macOS 12).
# Rpath /usr/lib/swift je prvi, pa na 12+ i dalje koristi sistemsku biblioteku.
CONC=/Library/Developer/CommandLineTools/usr/lib/swift-5.5/macosx/libswift_Concurrency.dylib
[ -f "$CONC" ] || CONC="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift-5.5/macosx/libswift_Concurrency.dylib"
if [ -f "$CONC" ]; then
  mkdir -p "$APP/Contents/Frameworks"
  cp "$CONC" "$APP/Contents/Frameworks/"
  codesign --force --sign - "$APP/Contents/Frameworks/libswift_Concurrency.dylib"
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/MacRDP"
  # izbaci rpath-ove ka alatima ovog Mac-a (ne postoje kod korisnika)
  for r in /Library/Developer/CommandLineTools/usr/lib/swift-5.5/macosx /Library/Developer/CommandLineTools/Library/Developer/Frameworks; do
    install_name_tool -delete_rpath "$r" "$APP/Contents/MacOS/MacRDP" 2>/dev/null || true
  done
else
  echo "UPOZORENJE: libswift_Concurrency.dylib nije pronađen — app neće raditi na macOS 10.15/11"
fi

codesign --force --deep --sign - "$APP"
echo "Gotovo: $APP"

echo "Arhitekture: $(lipo -archs "$APP/Contents/MacOS/MacRDP")"

if [ $INSTALL = 1 ]; then
  rm -rf /Applications/MacRDP.app
  cp -R "$APP" /Applications/
  echo "Instalirano u /Applications/MacRDP.app"
fi
