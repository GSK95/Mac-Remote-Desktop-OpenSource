#!/bin/zsh
# Ugrađuje FreeRDP (sdl-freerdp + sve njegove dylib-ove) u MacRDP.app, tako da aplikacija radi bez instalacije.
#   Contents/Helpers/sdl-freerdp
#   Contents/Frameworks/*.dylib
# Sve zavisnosti van sistema dobijaju @rpath putanju; ništa ne pokazuje na ~/.local, /opt/homebrew ni /usr/local.
# Upotreba: scripts/bundle_freerdp.sh <MacRDP.app> [prefix]
set -euo pipefail
APP=${1:?putanja do MacRDP.app}
PREFIX=${2:-$HOME/Library/Caches/MacRDP/universal}
SRC_BIN="$PREFIX/bin/sdl-freerdp"; [ -x "$SRC_BIN" ] || SRC_BIN="$PREFIX/bin/sdl-freerdp3"
[ -x "$SRC_BIN" ] || { echo "GREŠKA: nema $PREFIX/bin/sdl-freerdp (pokreni scripts/build_freerdp_universal.sh)"; exit 1; }

HELP="$APP/Contents/Helpers"; FW="$APP/Contents/Frameworks"
mkdir -p "$HELP" "$FW"
cp -f "$SRC_BIN" "$HELP/sdl-freerdp"
chmod u+w "$HELP/sdl-freerdp"

is_system() { [[ $1 == /usr/lib/* || $1 == /System/* ]]; }
deps() { otool -L "$1" | awk '/^\t/{print $1}' | sort -u; }

# Skupi sve dylib-ove rekurzivno (po imenu koje se traži, npr. libSDL3.0.dylib)
typeset -A seen
queue=("$HELP/sdl-freerdp")
while (( ${#queue} )); do
  f=${queue[1]}; queue=("${queue[@]:1}")
  for d in $(deps "$f"); do
    is_system "$d" && continue
    name=${d##*/}
    [[ -n ${seen[$name]:-} ]] && continue
    real="$PREFIX/lib/$name"
    [ -e "$real" ] || real=$d
    [ -e "$real" ] || { echo "GREŠKA: ne nalazim zavisnost $d (iz $f)"; exit 1; }
    seen[$name]=1
    cp -fL "$real" "$FW/$name"; chmod u+w "$FW/$name"
    queue+=("$FW/$name")
  done
done

# Prepravi install_name i reference na @rpath
fix() {
  local f=$1
  for d in $(deps "$f"); do
    is_system "$d" && continue
    [[ $d == @rpath/* ]] && continue
    install_name_tool -change "$d" "@rpath/${d##*/}" "$f" 2>/dev/null
  done
  for r in $(otool -l "$f" | awk '/cmd LC_RPATH/{getline; getline; print $2}' | sort -u); do
    install_name_tool -delete_rpath "$r" "$f" 2>/dev/null || true
  done
}
for lib in "$FW"/*.dylib; do
  install_name_tool -id "@rpath/${lib##*/}" "$lib" 2>/dev/null
  fix "$lib"
  install_name_tool -add_rpath "@loader_path" "$lib"
done
fix "$HELP/sdl-freerdp"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$HELP/sdl-freerdp"

# Ad-hoc potpis (arm64 ne pokreće nepotpisan kod; install_name_tool poništava potpis)
for f in "$FW"/*.dylib "$HELP/sdl-freerdp"; do codesign --force --sign - "$f"; done

# Provera: nijedna apsolutna putanja van sistema
bad=0
for f in "$FW"/*.dylib "$HELP/sdl-freerdp"; do
  for d in $(deps "$f"); do
    is_system "$d" || [[ $d == @rpath/* ]] || { echo "LOŠA ZAVISNOST: $f -> $d"; bad=1; }
  done
done
(( bad == 0 )) || exit 1
echo "Ugrađen FreeRDP: $(ls "$FW" | wc -l | tr -d ' ') biblioteka, $(lipo -archs "$HELP/sdl-freerdp")"
