#!/bin/zsh
# Brza instalacija FreeRDP-a (SDL3 klijent) bez Homebrew-a.
# Gradi samo ono što RDP klijentu treba: OpenSSL, SDL3, SDL3_ttf i FreeRDP.
# Preuzima zvanični CMake binarni paket umesto da ga kompajlira.
# Sve ide u ~/.local/macrdp (ništa ne dira sistem i ne traži sudo).
#
# Izlaz: linije "==> [n/7] ..." za napredak (koristi ih MacRDP).
set -euo pipefail

PREFIX="${MACRDP_PREFIX:-$HOME/.local/macrdp}"
WORK="${MACRDP_WORK:-$HOME/Library/Caches/MacRDP/build}"
JOBS=$(sysctl -n hw.ncpu)
ARCH=$(uname -m)

CMAKE_VER=4.5.1
OPENSSL_VER=3.5.10;  OPENSSL_SHA=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
SDL3_VER=3.4.22;     SDL3_SHA=60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427
SDL3TTF_VER=3.2.2;   SDL3TTF_SHA=63547d58d0185c833213885b635a2c0548201cc8f301e6587c0be1a67e1e045d
FFMPEG_VER=8.0.4;    FFMPEG_SHA=4ac09a40b68b0d5328c195b264ed92021d821bfc26dfba80c3be25c47aec2e3a
FREERDP_VER=3.34.2;  FREERDP_SHA=257b0a89562166adc3e752a2425a4e26dead741f2eaed8afefb741c8f631d187

mkdir -p "$PREFIX" "$WORK/src"
export PATH="$PREFIX/bin:$PREFIX/cmake/CMake.app/Contents/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export MACOSX_DEPLOYMENT_TARGET=$(sw_vers -productVersion | cut -d. -f1).0

fetch() { # url sha256 file
  local url=$1 sha=$2 out="$WORK/src/$3"
  if [ ! -f "$out" ] || [ "$(shasum -a 256 "$out" | cut -d' ' -f1)" != "$sha" ]; then
    echo "Preuzimam $url"
    curl -fL --retry 3 --progress-bar -o "$out.part" "$url"
    mv "$out.part" "$out"
  fi
  local got=$(shasum -a 256 "$out" | cut -d' ' -f1)
  if [ -n "$sha" ] && [ "$got" != "$sha" ]; then echo "GREŠKA: pogrešan SHA-256 za $3"; exit 1; fi
}
unpack() { rm -rf "$WORK/$2"; mkdir -p "$WORK/$2"; tar -xzf "$WORK/src/$1" -C "$WORK/$2" --strip-components=1; }
done_mark() { touch "$PREFIX/.done-$1"; }
is_done() { [ -f "$PREFIX/.done-$1" ]; }

# 1. CMake (zvanični binarni paket + provera SHA-256 iz zvanične liste)
echo "==> [1/7] CMake $CMAKE_VER"
if ! is_done cmake-$CMAKE_VER; then
  base="https://github.com/Kitware/CMake/releases/download/v$CMAKE_VER"
  curl -fsSL --retry 3 -o "$WORK/src/cmake-sha.txt" "$base/cmake-$CMAKE_VER-SHA-256.txt"
  CMAKE_SHA=$(grep "cmake-$CMAKE_VER-macos-universal.tar.gz" "$WORK/src/cmake-sha.txt" | cut -d' ' -f1)
  fetch "$base/cmake-$CMAKE_VER-macos-universal.tar.gz" "$CMAKE_SHA" cmake.tar.gz
  rm -rf "$PREFIX/cmake"; mkdir -p "$PREFIX/cmake"
  tar -xzf "$WORK/src/cmake.tar.gz" -C "$PREFIX/cmake" --strip-components=1
  done_mark cmake-$CMAKE_VER
fi
cmake --version | head -1

CM=(-G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX"
    -DCMAKE_PREFIX_PATH="$PREFIX" -DCMAKE_INSTALL_RPATH="$PREFIX/lib" -DCMAKE_OSX_ARCHITECTURES="$ARCH")

# 2. OpenSSL
echo "==> [2/7] OpenSSL $OPENSSL_VER"
if ! is_done openssl-$OPENSSL_VER; then
  fetch "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VER/openssl-$OPENSSL_VER.tar.gz" $OPENSSL_SHA openssl.tar.gz
  unpack openssl.tar.gz openssl
  cd "$WORK/openssl"
  target=darwin64-x86_64-cc; [ "$ARCH" = arm64 ] && target=darwin64-arm64-cc
  ./Configure $target --prefix="$PREFIX" --openssldir="$PREFIX/ssl" --libdir=lib shared no-tests no-docs
  make -j$JOBS
  make install_sw install_ssldirs
  done_mark openssl-$OPENSSL_VER
fi

# 3. SDL3
echo "==> [3/7] SDL3 $SDL3_VER"
if ! is_done sdl3-$SDL3_VER; then
  fetch "https://github.com/libsdl-org/SDL/releases/download/release-$SDL3_VER/SDL3-$SDL3_VER.tar.gz" $SDL3_SHA sdl3.tar.gz
  unpack sdl3.tar.gz sdl3
  cmake -S "$WORK/sdl3" -B "$WORK/sdl3/build" "${CM[@]}" -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_TEST_LIBRARY=OFF
  cmake --build "$WORK/sdl3/build" -j$JOBS
  cmake --install "$WORK/sdl3/build"
  done_mark sdl3-$SDL3_VER
fi

# 4. SDL3_ttf (freetype i harfbuzz ugrađeni)
echo "==> [4/7] SDL3_ttf $SDL3TTF_VER"
if ! is_done sdl3ttf-$SDL3TTF_VER; then
  fetch "https://github.com/libsdl-org/SDL_ttf/releases/download/release-$SDL3TTF_VER/SDL3_ttf-$SDL3TTF_VER.tar.gz" $SDL3TTF_SHA sdl3ttf.tar.gz
  unpack sdl3ttf.tar.gz sdl3ttf
  echo "Preuzimam ugrađene biblioteke (freetype, harfbuzz)"
  (cd "$WORK/sdl3ttf" && sh external/download.sh)
  cmake -S "$WORK/sdl3ttf" -B "$WORK/sdl3ttf/build" "${CM[@]}" -DSDLTTF_VENDORED=ON -DSDLTTF_SAMPLES=OFF \
        -DSDLTTF_HARFBUZZ=ON -DSDLTTF_PLUTOSVG=OFF
  cmake --build "$WORK/sdl3ttf/build" -j$JOBS
  cmake --install "$WORK/sdl3ttf/build"
  done_mark sdl3ttf-$SDL3TTF_VER
fi

# 5. FFmpeg (samo audio kodeci: AAC/MP3 za zvuk sa servera i mikrofon; video ide preko VideoToolbox-a)
echo "==> [5/7] FFmpeg $FFMPEG_VER (audio)"
if ! is_done ffmpeg-$FFMPEG_VER; then
  fetch "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VER.tar.xz" $FFMPEG_SHA ffmpeg.tar.xz
  rm -rf "$WORK/ffmpeg"; mkdir -p "$WORK/ffmpeg"; tar -xJf "$WORK/src/ffmpeg.tar.xz" -C "$WORK/ffmpeg" --strip-components=1
  cd "$WORK/ffmpeg"
  ./configure --prefix="$PREFIX" --enable-shared --disable-static --disable-programs --disable-doc \
    --disable-everything --disable-network --disable-autodetect --disable-x86asm \
    --disable-avformat --disable-avdevice --disable-avfilter --disable-swscale \
    --enable-swresample --enable-decoder=aac,aac_latm,mp3,mp3float,pcm_s16le,adpcm_ms,adpcm_ima_wav,gsm_ms \
    --enable-encoder=aac,pcm_s16le --enable-parser=aac,mpegaudio \
    --install-name-dir="$PREFIX/lib"
  make -j$JOBS
  make install
  done_mark ffmpeg-$FFMPEG_VER
fi

# 6. FreeRDP (samo SDL3 klijent, bez X11/ffmpeg/servera)
echo "==> [6/7] FreeRDP $FREERDP_VER"
if ! is_done freerdp-$FREERDP_VER-r3; then
  fetch "https://github.com/FreeRDP/FreeRDP/archive/refs/tags/$FREERDP_VER.tar.gz" $FREERDP_SHA freerdp.tar.gz
  unpack freerdp.tar.gz freerdp
  cmake -S "$WORK/freerdp" -B "$WORK/freerdp/build" "${CM[@]}" \
    -DOPENSSL_ROOT_DIR="$PREFIX" \
    -DWITH_CLIENT_SDL=ON -DWITH_CLIENT_SDL3=ON -DWITH_CLIENT_SDL2=OFF -DWITH_CLIENT_MAC=OFF \
    -DWITH_X11=OFF -DWITH_SERVER=OFF -DWITH_SHADOW=OFF -DWITH_PROXY=OFF -DWITH_SAMPLE=OFF \
    -DWITH_PLATFORM_SERVER=OFF -DWITH_FFMPEG=ON -DWITH_SWSCALE=OFF -DWITH_DSP_FFMPEG=ON -DWITH_APPLE_VIDEOTOOLBOX=ON \
    -DWITH_VIDEO_FFMPEG=OFF -DWITH_FFMPEG_HWACCEL=OFF -DWITH_FUSE=OFF -DWITH_KRB5=OFF -DWITH_FIDO2=OFF -DWITH_WEBVIEW=OFF \
    -DWITH_AAD=OFF -DWITH_JSON_DISABLED=ON -DWITH_URIPARSER=OFF -DCHANNEL_URBDRC=OFF \
    -DWITH_SDL_IMAGE_DIALOGS=OFF -DWITH_MANPAGES=OFF -DBUILD_TESTING=OFF -DWITH_CUPS=ON \
    -DWITH_VERBOSE_WINPR_ASSERT=OFF -DWITH_LIBSYSTEMD=OFF -DWITH_OSS=OFF -DWITH_ALSA=OFF -DWITH_PULSE=OFF -DWITH_OPUS=OFF
  cmake --build "$WORK/freerdp/build" -j$JOBS
  cmake --install "$WORK/freerdp/build"
  done_mark freerdp-$FREERDP_VER-r3
fi

# 6. Provera
echo "==> [7/7] Provera"
BIN="$PREFIX/bin/sdl-freerdp"
[ -x "$BIN" ] || BIN="$PREFIX/bin/sdl-freerdp3"
"$BIN" /version
echo "MACRDP_FREERDP_OK $BIN"
