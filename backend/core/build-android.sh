#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
out="$1"
mkdir -p "$out"
export CARGO_TARGET_DIR="$(dirname "$out")/cargo"
if [[ "$2" == host ]]; then
  # Local JVM tests exercise exactly the same JNI layer as the APK.
  os=$(uname -s | tr '[:upper:]' '[:lower:]')
  ext=so
  if [[ "$os" == darwin ]]; then ext=dylib; fi
  cargo build --locked --offline --release -p velvet-ffi
  cc -O2 -shared -fPIC -Iffi/include -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/$os" \
     ffi/android.c "$CARGO_TARGET_DIR/release/libvelvet_ffi.a" -lm -ldl -lpthread -o "$out/libvelvet_core.$ext"
  exit 0
fi
ndk="$3"
case "$(uname -s)" in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) echo 'A macOS or Linux NDK host is required' >&2; exit 1 ;;
esac
for abi in ${2//,/ }; do
  case "$abi" in
    arm64-v8a) target=aarch64-linux-android ;;
    armeabi-v7a) target=armv7-linux-androideabi ;;
    x86_64) target=x86_64-linux-android ;;
    x86) target=i686-linux-android ;;
    *) echo "Unsupported ABI: $abi" >&2; exit 1 ;;
  esac
  cc="$ndk/toolchains/llvm/prebuilt/$host/bin/${target/armv7/armv7a}26-clang"
  cargo build --locked --offline --target "$target" --release -p velvet-ffi
  mkdir -p "$out/$abi"
  "$cc" -O2 -shared -fPIC -Iffi/include ffi/android.c \
    "$CARGO_TARGET_DIR/$target/release/libvelvet_ffi.a" -ldl -lm -llog -Wl,-z,defs \
    -Wl,--exclude-libs,ALL -Wl,--gc-sections -Wl,-z,max-page-size=16384 -s -o "$out/$abi/libvelvet_core.so"
done
