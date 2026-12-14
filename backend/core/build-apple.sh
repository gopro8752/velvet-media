#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:/opt/homebrew/bin:$PATH"
export CARGO_TARGET_DIR="$PROJECT_TEMP_DIR/VelvetCore"
mkdir -p "$DERIVED_FILE_DIR"
libraries=()
for arch in $ARCHS; do
  case "$PLATFORM_NAME/$arch" in
    iphoneos/arm64) target=aarch64-apple-ios ;;
    iphonesimulator/arm64) target=aarch64-apple-ios-sim ;;
    iphonesimulator/x86_64) target=x86_64-apple-ios ;;
    appletvos/arm64) target=aarch64-apple-tvos ;;
    appletvsimulator/arm64) target=aarch64-apple-tvos-sim ;;
    *) echo "error: Velvet Core requires an Apple Silicon tvOS simulator or supported iOS destination ($PLATFORM_NAME/$arch)"; exit 1 ;;
  esac
  cargo build --locked --offline --release -p velvet-ffi --target "$target"
  libraries+=("$CARGO_TARGET_DIR/$target/release/libvelvet_ffi.a")
done
xcrun lipo -create "${libraries[@]}" -output "$DERIVED_FILE_DIR/libvelvet_ffi.a"
