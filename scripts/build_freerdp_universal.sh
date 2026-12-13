#!/bin/zsh
# Gradi FreeRDP (SDL3 klijent) kao UNIVERSAL (arm64 + x86_64) za ugradnju u MacRDP.app.
# Radi na Intel i Apple Silicon Mac-ovima, od macOS 10.15 (Intel) / 11.0 (Apple Silicon) naviše.
# Iste verzije i SHA-256 kao scripts/build_freerdp.sh.
#
# Izlaz: $PREFIX (podrazumevano ~/Library/Caches/MacRDP/universal) sa bin/sdl-freerdp i lib/*.dylib.
# build.sh odatle pakuje sve u MacRDP.app (scripts/bundle_freerdp.sh).
# Svaki završen korak se pamti (.done-*), pa ponovno pokretanje nastavlja gde je stalo.
set -euo pipefail

PREFIX="${MACRDP_UNIVERSAL_PREFIX:-$HOME/Library/Caches/MacRDP/universal}"
WORK="${MACRDP_UNIVERSAL_WORK:-$HOME/Library/Caches/MacRDP/build-universal}"
SRC="${MACRDP_SRC:-$HOME/Library/Caches/MacRDP/build/src}"   # deli preuzete arhive sa build_freerdp.sh
JOBS=$(sysctl -n hw.ncpu)
ARCHS=(arm64 x86_64)
export MACOSX_DEPLOYMENT_TARGET="${MACRDP_MIN_MACOS:-10.15}"  # arm64 slice automatski dobija 11.0

CMAKE_VER=4.5.1
OPENSSL_VER=3.5.10;  OPENSSL_SHA=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
SDL3_VER=3.4.22;     SDL3_SHA=60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427
SDL3TTF_VER=3.2.2;   SDL3TTF_SHA=63547d58d0185c833213885b635a2c0548201cc8f301e6587c0be1a67e1e045d
FFMPEG_VER=8.0.4;    FFMPEG_SHA=4ac09a40b68b0d5328c195b264ed92021d821bfc26dfba80c3be25c47aec2e3a
FREERDP_VER=3.34.2;  FREERDP_SHA=257b0a89562166adc3e752a2425a4e26dead741f2eaed8afefb741c8f631d187

mkdir -p "$PREFIX/bin" "$PREFIX/lib" "$PREFIX/include" "$WORK" "$SRC"
export PATH="$PREFIX/cmake/CMake.app/Contents/bin:$HOME/.local/macrdp/cmake/CMake.app/Contents/bin:/usr/bin:/bin:/usr/sbin:/sbin"

fetch() { # url sha256 file
  local url=$1 sha=$2 out="$SRC/$3"
  if [ ! -f "$out" ] || [ "$(shasum -a 256 "$out" | cut -d' ' -f1)" != "$sha" ]; then
    echo "Preuzimam $url"
    curl -fL --retry 3 --progress-bar -o "$out.part" "$url"
    mv "$out.part" "$out"
  fi
  local got=$(shasum -a 256 "$out" | cut -d' ' -f1)
  if [ -n "$sha" ] && [ "$got" != "$sha" ]; then echo "GREŠKA: pogrešan SHA-256 za $3"; exit 1; fi
}
unpack() { rm -rf "$WORK/$2"; mkdir -p "$WORK/$2"; tar -xf "$SRC/$1" -C "$WORK/$2" --strip-components=1; }
done_mark() { touch "$PREFIX/.done-$1"; }
is_done() { [ -f "$PREFIX/.done-$1" ]; }

# Spaja instalacije po arhitekturi (DESTDIR/$PREFIX) u $PREFIX: Mach-O fajlovi -> lipo, ostalo se kopira.
merge_arch_dests() { # base (u njemu arm64/ i x86_64/ DESTDIR-ovi)
  local base=$1 first="$1/${ARCHS[1]}$PREFIX"
  (cd "$first" && find . -type d) | while read -r d; do mkdir -p "$PREFIX/$d"; done
  (cd "$first" && find . -type l) | while read -r l; do rm -f "$PREFIX/$l"; cp -P "$first/$l" "$PREFIX/$l"; done
  (cd "$first" && find . -type f) | while read -r f; do
    if file -b "$first/$f" | grep -q "Mach-O"; then
      local parts=()
      for a in "${ARCHS[@]}"; do parts+=("$base/$a$PREFIX/$f"); done
      rm -f "$PREFIX/$f"; lipo -create "${parts[@]}" -output "$PREFIX/$f"
    else
      cp -f "$first/$f" "$PREFIX/$f"
    fi
  done
}

# 1. CMake (koristi postojeći iz ~/.local/macrdp ako ga ima)
echo "==> [1/7] CMake $CMAKE_VER"
if ! command -v cmake >/dev/null; then
  base="https://github.com/Kitware/CMake/releases/download/v$CMAKE_VER"
  curl -fsSL --retry 3 -o "$SRC/cmake-sha.txt" "$base/cmake-$CMAKE_VER-SHA-256.txt"
  CMAKE_SHA=$(grep "cmake-$CMAKE_VER-macos-universal.tar.gz" "$SRC/cmake-sha.txt" | cut -d' ' -f1)
  fetch "$base/cmake-$CMAKE_VER-macos-universal.tar.gz" "$CMAKE_SHA" cmake.tar.gz
  rm -rf "$PREFIX/cmake"; mkdir -p "$PREFIX/cmake"
  tar -xzf "$SRC/cmake.tar.gz" -C "$PREFIX/cmake" --strip-components=1
fi
cmake --version | head -1

CM=(-G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX"
    -DCMAKE_PREFIX_PATH="$PREFIX" -DCMAKE_INSTALL_RPATH="@loader_path/../lib"
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local")

# 2. OpenSSL — po arhitekturi, pa lipo. no-module: legacy provider (MD4 za NTLM) ide u libcrypto,
#    pa ne zavisi od apsolutne putanje do ossl-modules.
echo "==> [2/7] OpenSSL $OPENSSL_VER (arm64 + x86_64)"
if ! is_done openssl-$OPENSSL_VER; then
  fetch "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VER/openssl-$OPENSSL_VER.tar.gz" $OPENSSL_SHA openssl.tar.gz
  rm -rf "$WORK/openssl-dest"
  for a in "${ARCHS[@]}"; do
    unpack openssl.tar.gz openssl-$a
    cd "$WORK/openssl-$a"
    target=darwin64-x86_64-cc; [ "$a" = arm64 ] && target=darwin64-arm64-cc
    ./Configure $target --prefix="$PREFIX" --openssldir="$PREFIX/ssl" --libdir=lib \
      shared no-module no-tests no-docs -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET
    make -j$JOBS
    make install_sw DESTDIR="$WORK/openssl-dest/$a"
  done
  merge_arch_dests "$WORK/openssl-dest"
  done_mark openssl-$OPENSSL_VER
fi

# 3. SDL3 (CMake universal)
echo "==> [3/7] SDL3 $SDL3_VER (universal)"
if ! is_done sdl3-$SDL3_VER; then
  fetch "https://github.com/libsdl-org/SDL/releases/download/release-$SDL3_VER/SDL3-$SDL3_VER.tar.gz" $SDL3_SHA sdl3.tar.gz
  unpack sdl3.tar.gz sdl3
  cmake -S "$WORK/sdl3" -B "$WORK/sdl3/build" "${CM[@]}" -DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" \
    -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_TEST_LIBRARY=OFF
  cmake --build "$WORK/sdl3/build" -j$JOBS
  cmake --install "$WORK/sdl3/build"
  done_mark sdl3-$SDL3_VER
fi

# 4. SDL3_ttf (CMake universal, freetype i harfbuzz ugrađeni)
echo "==> [4/7] SDL3_ttf $SDL3TTF_VER (universal)"
if ! is_done sdl3ttf-$SDL3TTF_VER; then
  fetch "https://github.com/libsdl-org/SDL_ttf/releases/download/release-$SDL3TTF_VER/SDL3_ttf-$SDL3TTF_VER.tar.gz" $SDL3TTF_SHA sdl3ttf.tar.gz
  unpack sdl3ttf.tar.gz sdl3ttf
  (cd "$WORK/sdl3ttf" && sh external/download.sh)
  cmake -S "$WORK/sdl3ttf" -B "$WORK/sdl3ttf/build" "${CM[@]}" -DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" \
    -DSDLTTF_VENDORED=ON -DSDLTTF_SAMPLES=OFF -DSDLTTF_HARFBUZZ=ON -DSDLTTF_PLUTOSVG=OFF
  cmake --build "$WORK/sdl3ttf/build" -j$JOBS
  cmake --install "$WORK/sdl3ttf/build"
  done_mark sdl3ttf-$SDL3TTF_VER
fi

# 5. FFmpeg (samo audio kodeci) — po arhitekturi, pa lipo
echo "==> [5/7] FFmpeg $FFMPEG_VER (audio, arm64 + x86_64)"
if ! is_done ffmpeg-$FFMPEG_VER; then
  fetch "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VER.tar.xz" $FFMPEG_SHA ffmpeg.tar.xz
  rm -rf "$WORK/ffmpeg-dest"
  for a in "${ARCHS[@]}"; do
    unpack ffmpeg.tar.xz ffmpeg-$a
    cd "$WORK/ffmpeg-$a"
    cross=(); [ "$a" != "$(uname -m)" ] && cross=(--enable-cross-compile)
    farch=$a; [ "$a" = arm64 ] && farch=aarch64
    ./configure --prefix="$PREFIX" "${cross[@]}" --arch=$farch --target-os=darwin \
      --cc="clang -arch $a" --extra-cflags="-mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET" \
      --extra-ldflags="-arch $a -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET" \
      --enable-shared --disable-static --disable-programs --disable-doc \
      --disable-everything --disable-network --disable-autodetect --disable-x86asm \
      --disable-avformat --disable-avdevice --disable-avfilter --disable-swscale \
      --enable-swresample --enable-decoder=aac,aac_latm,mp3,mp3float,pcm_s16le,adpcm_ms,adpcm_ima_wav,gsm_ms \
      --enable-encoder=aac,pcm_s16le --enable-parser=aac,mpegaudio \
      --install-name-dir="$PREFIX/lib"
    make -j$JOBS
    make install DESTDIR="$WORK/ffmpeg-dest/$a"
  done
  merge_arch_dests "$WORK/ffmpeg-dest"
  done_mark ffmpeg-$FFMPEG_VER
fi

# 6. FreeRDP — po arhitekturi (SIMD detekcija u CMake-u ne podnosi dve arhitekture odjednom), pa lipo
echo "==> [6/7] FreeRDP $FREERDP_VER (arm64 + x86_64)"
if ! is_done freerdp-$FREERDP_VER; then
  fetch "https://github.com/FreeRDP/FreeRDP/archive/refs/tags/$FREERDP_VER.tar.gz" $FREERDP_SHA freerdp.tar.gz
  unpack freerdp.tar.gz freerdp
  rm -rf "$WORK/freerdp-dest"
  for a in "${ARCHS[@]}"; do
    proc=$a; [ "$a" = arm64 ] && proc=aarch64
    # CMake poštuje CMAKE_SYSTEM_PROCESSOR samo u cross režimu (CMAKE_SYSTEM_NAME zadat); inače uzme host
    # arhitekturu i FreeRDP doda -msse* flagove i za arm64.
    xc=(); [ "$a" != "$(uname -m)" ] && xc=(-DCMAKE_SYSTEM_NAME=Darwin)
    rm -rf "$WORK/freerdp/build-$a"
    cmake -S "$WORK/freerdp" -B "$WORK/freerdp/build-$a" "${CM[@]}" "${xc[@]}" \
      -DCMAKE_OSX_ARCHITECTURES=$a -DCMAKE_SYSTEM_PROCESSOR=$proc \
      -DOPENSSL_ROOT_DIR="$PREFIX" \
      -DWITH_CLIENT_SDL=ON -DWITH_CLIENT_SDL3=ON -DWITH_CLIENT_SDL2=OFF -DWITH_CLIENT_MAC=OFF \
      -DWITH_X11=OFF -DWITH_SERVER=OFF -DWITH_SHADOW=OFF -DWITH_PROXY=OFF -DWITH_SAMPLE=OFF \
      -DWITH_PLATFORM_SERVER=OFF -DWITH_FFMPEG=ON -DWITH_SWSCALE=OFF -DWITH_DSP_FFMPEG=ON -DWITH_APPLE_VIDEOTOOLBOX=ON \
      -DWITH_VIDEO_FFMPEG=OFF -DWITH_FFMPEG_HWACCEL=OFF -DWITH_FUSE=OFF -DWITH_KRB5=OFF -DWITH_FIDO2=OFF -DWITH_WEBVIEW=OFF \
      -DWITH_AAD=OFF -DWITH_JSON_DISABLED=ON -DWITH_URIPARSER=OFF -DCHANNEL_URBDRC=OFF \
      -DWITH_SDL_IMAGE_DIALOGS=OFF -DWITH_MANPAGES=OFF -DBUILD_TESTING=OFF -DWITH_CUPS=ON \
      -DWITH_VERBOSE_WINPR_ASSERT=OFF -DWITH_LIBSYSTEMD=OFF -DWITH_OSS=OFF -DWITH_ALSA=OFF -DWITH_PULSE=OFF -DWITH_OPUS=OFF
    cmake --build "$WORK/freerdp/build-$a" -j$JOBS
    DESTDIR="$WORK/freerdp-dest/$a" cmake --install "$WORK/freerdp/build-$a"
  done
  merge_arch_dests "$WORK/freerdp-dest"
  done_mark freerdp-$FREERDP_VER
fi

echo "==> [7/7] Provera"
BIN="$PREFIX/bin/sdl-freerdp"; [ -x "$BIN" ] || BIN="$PREFIX/bin/sdl-freerdp3"
lipo -info "$BIN"
"$BIN" /version
echo "MACRDP_FREERDP_UNIVERSAL_OK $BIN"
