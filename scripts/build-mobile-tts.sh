#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Telefonlarda doğal dublajın ses motoru (mobile/tts, pocket-tts çalışma ortamı) için derleme.
#   ios      → mobile/tts/build/CouchSubsTTS.xcframework (iPhone arm64 + simülatör arm64; Mac'te, Xcode ile)
#   android  → mobile/tts/build/android/<abi>/libcouchsubs_tts.so (cargo-ndk ve ANDROID_NDK_HOME gerekir)
# Kullanım: scripts/build-mobile-tts.sh [ios|android]
set -euo pipefail
cd "$(dirname "$0")/../mobile/tts"
OUT=build
mkdir -p "$OUT"

case "${1:-ios}" in
  ios)
    export IPHONEOS_DEPLOYMENT_TARGET=16.0
    TARGETS=(aarch64-apple-ios aarch64-apple-ios-sim)
    rustup target add "${TARGETS[@]}" > /dev/null
    for target in "${TARGETS[@]}"; do
      cargo build --release --lib --features accelerate --target "$target"
    done
    HEADERS="$OUT/headers"
    rm -rf "$HEADERS" "$OUT/CouchSubsTTS.xcframework"
    mkdir -p "$HEADERS"
    cp include/couchsubs_tts.h "$HEADERS/"
    # Swift'te `import CCouchSubsTTS`; kitaplık XCFramework'ten bağlanır.
    cat > "$HEADERS/module.modulemap" <<'EOF'
module CCouchSubsTTS {
    header "couchsubs_tts.h"
    export *
}
EOF
    xcodebuild -create-xcframework \
      -library target/aarch64-apple-ios/release/libcouchsubs_tts.a -headers "$HEADERS" \
      -library target/aarch64-apple-ios-sim/release/libcouchsubs_tts.a -headers "$HEADERS" \
      -output "$OUT/CouchSubsTTS.xcframework"
    echo "Hazır: $OUT/CouchSubsTTS.xcframework"
    ;;
  android)
    : "${ANDROID_NDK_HOME:?ANDROID_NDK_HOME gerekli}"
    command -v cargo-ndk > /dev/null || cargo install cargo-ndk --locked
    rustup target add aarch64-linux-android x86_64-linux-android > /dev/null
    cargo ndk -t arm64-v8a -t x86_64 -P 26 -o "$OUT/android" build --release --lib
    echo "Hazır: $OUT/android"
    ;;
  *) echo "Kullanım: $0 [ios|android]"; exit 1 ;;
esac
