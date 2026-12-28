#!/usr/bin/env bash
# One-command build for BiliView Android (minSdk 26, arm64-v8a + armeabi-v7a).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_TYPE="${1:-debug}"
if [ "$BUILD_TYPE" != "debug" ] && [ "$BUILD_TYPE" != "release" ]; then
  echo "Usage: $0 [debug|release]" >&2
  exit 1
fi

VERSION="${BILI_VERSION:-1.1.2}"
ABIS="${BILI_ABIS:-arm64-v8a,armeabi-v7a}"
if [ "$BUILD_TYPE" = "release" ]; then
  AUTOMATION="${BILI_AUTOMATION:-0}"
else
  AUTOMATION="${BILI_AUTOMATION:-1}"
fi

SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
if [ ! -d "$SDK/platforms" ]; then
  echo "Android SDK not found at $SDK (set ANDROID_SDK_ROOT)." >&2
  exit 1
fi

NDK_VERSION="${ANDROID_NDK_VERSION:-27.3.13750724}"
NDK="$SDK/ndk/$NDK_VERSION"
if [ ! -d "$NDK" ]; then
  NDK="$(ls -d "$SDK"/ndk/* 2>/dev/null | sort -V | tail -n1 || true)"
fi
if [ -z "$NDK" ] || [ ! -d "$NDK" ]; then
  echo "Android NDK not found under $SDK/ndk. Run: android sdk install ndk/27.3.13750724" >&2
  exit 1
fi

TOOLCHAIN_BIN=""
for host_dir in "$NDK"/toolchains/llvm/prebuilt/*/bin; do
  if [ -d "$host_dir" ]; then
    TOOLCHAIN_BIN="$host_dir"
    break
  fi
done
if [ -z "$TOOLCHAIN_BIN" ]; then
  echo "NDK LLVM toolchain bin directory not found in $NDK" >&2
  exit 1
fi

ANDROID_DIR="$ROOT/android"
JNI_C="$ANDROID_DIR/app/src/main/cpp/bili_jni.c"
JNI_LIBS="$ANDROID_DIR/app/src/main/jniLibs"
ARTIFACTS="$ROOT/artifacts/android"
mkdir -p "$JNI_LIBS" "$ARTIFACTS"

echo "[1/5] Android design & hygiene guardrails"
python3 "$ROOT/tools/check_design_android.py"

echo "[2/5] Syncing Android icons, mipmaps & backgrounds"
python3 "$ROOT/tools/export_android_assets.py"

echo "[3/5] Rust core + C JNI native build ($ABIS)"
NATIVE_HASH_FILE="$ANDROID_DIR/.native_build_hash"
CURRENT_HASH="$(
  {
    printf '%s\n' "$ABIS" "$NDK" "api26" "opt3-nouw-ver1"
    shasum -a 256 \
      "$ROOT/core/Cargo.toml" \
      "$ROOT/core/Cargo.lock" \
      "$ROOT/core/include/bili_core.h" \
      "$JNI_C" \
      "$ROOT"/core/src/*.rs
  } | shasum -a 256 | awk '{print $1}'
)"

NEED_NATIVE=0
if [ ! -f "$NATIVE_HASH_FILE" ] || [ "$(cat "$NATIVE_HASH_FILE")" != "$CURRENT_HASH" ]; then
  NEED_NATIVE=1
fi
IFS=',' read -r -a ABI_LIST <<< "$ABIS"
for abi in "${ABI_LIST[@]}"; do
  if [ ! -f "$JNI_LIBS/$abi/libbili_core.so" ]; then
    NEED_NATIVE=1
  fi
done

if [ "$NEED_NATIVE" -eq 1 ]; then
  LLVM_AR="$TOOLCHAIN_BIN/llvm-ar"
  LLVM_STRIP="$TOOLCHAIN_BIN/llvm-strip"

  for abi in "${ABI_LIST[@]}"; do
    case "$abi" in
      arm64-v8a)
        RUST_TARGET="aarch64-linux-android"
        CLANG="$TOOLCHAIN_BIN/aarch64-linux-android26-clang"
        LINKER_ENV="CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER"
        AR_ENV="AR_aarch64_linux_android"
        CC_ENV="CC_aarch64_linux_android"
        PAGE_FLAG="-Wl,-z,max-page-size=16384"
        ;;
      armeabi-v7a)
        RUST_TARGET="armv7-linux-androideabi"
        CLANG="$TOOLCHAIN_BIN/armv7a-linux-androideabi26-clang"
        LINKER_ENV="CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER"
        AR_ENV="AR_armv7_linux_androideabi"
        CC_ENV="CC_armv7_linux_androideabi"
        PAGE_FLAG=""
        ;;
      x86_64)
        RUST_TARGET="x86_64-linux-android"
        CLANG="$TOOLCHAIN_BIN/x86_64-linux-android26-clang"
        LINKER_ENV="CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER"
        AR_ENV="AR_x86_64_linux_android"
        CC_ENV="CC_x86_64_linux_android"
        PAGE_FLAG="-Wl,-z,max-page-size=16384"
        ;;
      *)
        echo "Unsupported ABI: $abi" >&2
        exit 1
        ;;
    esac

    echo "  -> cargo build --release --target $RUST_TARGET"
    (
      cd "$ROOT/core"
      env "$LINKER_ENV=$CLANG" "$AR_ENV=$LLVM_AR" "$CC_ENV=$CLANG" \
        RUSTFLAGS="-C force-unwind-tables=no" \
        cargo build --release --target "$RUST_TARGET"
    )

    mkdir -p "$JNI_LIBS/$abi"
    OUT_SO="$JNI_LIBS/$abi/libbili_core.so"
    VER_SCRIPT="$ANDROID_DIR/.bili_jni_exports.map"
    cat > "$VER_SCRIPT" <<'EOF'
{
  global:
    Java_com_dsh_bilinative_core_BiliCore_*;
  local:
    *;
};
EOF
    "$CLANG" -shared -O3 -fPIC -fno-unwind-tables -fno-asynchronous-unwind-tables \
      -Wall -Wextra -Werror=implicit-function-declaration \
      -Wl,--gc-sections -Wl,--exclude-libs,ALL -Wl,--version-script="$VER_SCRIPT" $PAGE_FLAG \
      -I "$ROOT/core/include" \
      "$JNI_C" \
      "$ROOT/core/target/$RUST_TARGET/release/libbili_core.a" \
      -ljnigraphics -llog -lm -o "$OUT_SO"
    rm -f "$VER_SCRIPT"
    "$LLVM_STRIP" --strip-unneeded "$OUT_SO"
    ls -lh "$OUT_SO"
  done
  printf '%s' "$CURRENT_HASH" > "$NATIVE_HASH_FILE"
else
  echo "  -> native libraries up to date (hash matched), skipping Rust/C rebuild"
fi

echo "[4/5] Gradle build ($BUILD_TYPE, BILI_AUTOMATION=$AUTOMATION)"
printf 'sdk.dir=%s\n' "$SDK" > "$ANDROID_DIR/local.properties"

if [ "$BUILD_TYPE" = "release" ]; then
  GRADLE_TASK="assembleRelease"
  APK_OUT_DIR="$ANDROID_DIR/app/build/outputs/apk/release"
else
  GRADLE_TASK="assembleDebug"
  APK_OUT_DIR="$ANDROID_DIR/app/build/outputs/apk/debug"
fi

(
  cd "$ANDROID_DIR"
  ANDROID_HOME="$SDK" ANDROID_SDK_ROOT="$SDK" \
    ./gradlew "$GRADLE_TASK" \
    -PBILI_VERSION="$VERSION" \
    -PBILI_AUTOMATION="$AUTOMATION" \
    -PBILI_ABIS="$ABIS"
)

echo "[5/5] Collecting APKs & SHA-256 checksums"
rm -f "$ARTIFACTS"/BiliView-"${VERSION}"-android-*.apk "$ARTIFACTS/SHA256SUMS.txt"
COPIED=0
for apk in "$APK_OUT_DIR"/*.apk; do
  [ -f "$apk" ] || continue
  base="$(basename "$apk")"
  case "$base" in
    *universal*)
      dest="$ARTIFACTS/BiliView-${VERSION}-android-${BUILD_TYPE}-universal.apk"
      ;;
    *arm64-v8a*)
      dest="$ARTIFACTS/BiliView-${VERSION}-android-${BUILD_TYPE}-arm64-v8a.apk"
      ;;
    *armeabi-v7a*)
      dest="$ARTIFACTS/BiliView-${VERSION}-android-${BUILD_TYPE}-armeabi-v7a.apk"
      ;;
    *)
      dest="$ARTIFACTS/$base"
      ;;
  esac
  cp -f "$apk" "$dest"
  COPIED=$((COPIED + 1))
done

if [ "$COPIED" -eq 0 ]; then
  echo "Error: no APK files produced in $APK_OUT_DIR" >&2
  exit 1
fi

(
  cd "$ARTIFACTS"
  shasum -a 256 *.apk > SHA256SUMS.txt
)
ls -lh "$ARTIFACTS"
cat "$ARTIFACTS/SHA256SUMS.txt"
