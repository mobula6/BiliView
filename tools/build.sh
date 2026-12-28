#!/bin/bash
# One-command build for the iPad / iOS 10.3.3 target.
# Requires: Command Line Tools clang, ldid, a local iPhoneOS10.3 SDK and the
# Rust aarch64-apple-ios standard library. No Xcode project is involved.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Point IOS10_SDK=/path/to/iPhoneOS10.3.sdk when building outside ./sdk or ~/sdk.
SDK="${IOS10_SDK:-}"
if [ -z "$SDK" ]; then
  for candidate in \
    "$ROOT/sdk/iPhoneOS10.3.sdk" \
    "$HOME/sdk/iPhoneOS10.3.sdk"; do
    if [ -d "$candidate/System/Library/Frameworks/UIKit.framework" ]; then
      SDK="$candidate"
      break
    fi
  done
fi
if [ -z "$SDK" ]; then
  SDK="$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)"
fi
VERSION="${BILI_VERSION:-1.0.0}"
BUILD="${BILI_BUILD:-1}"
AUTOMATION="${BILI_AUTOMATION:-0}"
BUNDLE_ID="${BILI_BUNDLE_ID:-com.dsh.bilinative}"
GITHUB_REPO="${BILI_GITHUB_REPO:-mobula6/BiliView}"
TEAM_PREFIX="${BILI_TEAM_PREFIX:-DSHBILI010}"
APP_NAME="BiliNativeRS"
OUT="${BILI_BUILD_OUTPUT:-$ROOT/build}"
APP="$OUT/$APP_NAME.app"
ARTIFACTS="${BILI_ARTIFACTS:-$ROOT/artifacts}"
IPA="$ARTIFACTS/BiliView-${VERSION}-iOS10.3.3.ipa"

if [ -z "$SDK" ] || [ ! -d "$SDK/System/Library/Frameworks/UIKit.framework" ]; then
  echo "iOS SDK not found (set IOS10_SDK=/path/to/iPhoneOS10.3.sdk); got: $SDK" >&2
  exit 1
fi

mkdir -p "$OUT" "$ARTIFACTS"
echo "[1/6] Design/API guardrails"
python3 "$ROOT/tools/check_design.py"

echo "[2/6] Rust core (aarch64-apple-ios)"
(
  cd "$ROOT/core"
  IPHONEOS_DEPLOYMENT_TARGET=10.3 cargo build --release --target aarch64-apple-ios
)
RUST_LIB="$ROOT/core/target/aarch64-apple-ios/release/libbili_core.a"
test -f "$RUST_LIB"
cp "$RUST_LIB" "$OUT/libbili_core.a"
strip -S "$OUT/libbili_core.a" 2>/dev/null || true

echo "[3/6] Compile Objective-C UI (automation=$AUTOMATION)"
rm -rf "$APP"
mkdir -p "$APP"
SOURCES=$(find "$ROOT/ios/App" "$ROOT/ios/UI" "$ROOT/ios/Network" -name '*.m' -print | sort)
clang -target arm64-apple-ios10.3 -miphoneos-version-min=10.3 -isysroot "$SDK" \
  -fobjc-arc -O2 -g0 -fno-objc-arc-exceptions -DBN_AUTOMATION="$AUTOMATION" \
  -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations \
  -Wno-nullability-completeness \
  -I "$ROOT/ios/UI" -I "$ROOT/ios/Network" -I "$ROOT/core/include" \
  -framework UIKit -framework Foundation -framework CoreGraphics \
  -framework QuartzCore -framework ImageIO -framework CoreFoundation \
  -framework AVFoundation -framework CoreMedia -framework MediaPlayer \
  -framework MediaToolbox -framework Accelerate -framework SystemConfiguration \
  -framework CoreLocation \
  -Wl,-ld_classic -Wl,-undefined,dynamic_lookup \
  -Wl,-needed_framework,Foundation -Wl,-needed_framework,UIKit \
  -Wl,-map,"$OUT/linkmap.txt" \
  -o "$APP/$APP_NAME" $SOURCES "$OUT/libbili_core.a" 2>&1 | tee "$OUT/compile.log"
if [ ! -x "$APP/$APP_NAME" ]; then
  echo "compile failed; see $OUT/compile.log" >&2
  exit 1
fi
if grep -q "warning:" "$OUT/compile.log"; then
  echo "compile warnings found:" >&2
  grep "warning:" "$OUT/compile.log" | head -30 >&2
fi

echo "[4/6] Resources and Info.plist"
cp "$ROOT/ios/Resources/AppIcons/"*.png "$APP/"
cp "$ROOT/ios/Resources/Icons/"*.png "$APP/"
if [ -d "$ROOT/ios/Resources/Backgrounds" ]; then
  cp "$ROOT/ios/Resources/Backgrounds/"*.jpg "$APP/"
fi
cp "$ROOT/ios/Resources/THIRD_PARTY_NOTICES.txt" "$APP/"
cp -R "$ROOT/ios/Resources/LaunchScreen.storyboardc" "$APP/LaunchScreen.storyboardc"

cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>CFBundleDisplayName</key><string>BiliView</string>
  <key>BNGitHubRepo</key><string>$GITHUB_REPO</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>BiliView</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleLocalizations</key><array><string>zh_CN</string></array>
  <key>LSRequiresIPhoneOS</key><true/>
  <key>MinimumOSVersion</key><string>10.3</string>
  <key>UIDeviceFamily</key><array><integer>2</integer></array>
  <key>UIRequiredDeviceCapabilities</key><array><string>arm64</string></array>
  <key>UISupportedInterfaceOrientations~ipad</key>
  <array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationPortraitUpsideDown</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
  </array>
  <key>UIRequiresFullScreen</key><false/>
  <key>UIStatusBarHidden</key><true/>
  <key>UIViewControllerBasedStatusBarAppearance</key><true/>
  <key>UIStatusBarStyle</key><string>UIStatusBarStyleLightContent</string>
  <key>UIBackgroundModes</key><array><string>audio</string></array>
  <key>UILaunchStoryboardName</key><string>LaunchScreen</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPhotoLibraryUsageDescription</key><string>用于保存图片到系统相册或选择自定义背景图片</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>用于获取当地经纬度以计算每日日出与日落时间，自动切换深浅外观</string>
  <key>NSAllowsArbitraryLoadsInMedia</key><true/>
  <key>NSAllowsLocalNetworking</key><true/>
  <key>CADisableMinimumFrameDuration</key><true/>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>$BUNDLE_ID</string>
    <key>CFBundleURLSchemes</key><array><string>bilinative</string><string>biliview</string></array>
  </dict></array>
  <key>CFBundleIcons~ipad</key><dict>
    <key>CFBundlePrimaryIcon</key><dict>
      <key>CFBundleIconFiles</key><array>
        <string>AppIcon60x60</string>
        <string>AppIcon76x76</string>
        <string>AppIcon83.5x83.5</string>
      </array>
    </dict>
  </dict>
</dict></plist>
PLIST
plutil -lint "$APP/Info.plist" >/dev/null

echo "[5/6] Ad-hoc signing with ldid"
ENTITLEMENTS="$OUT/.entitlements.plist"
cat > "$ENTITLEMENTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>application-identifier</key><string>${TEAM_PREFIX}.${BUNDLE_ID}</string>
  <key>keychain-access-groups</key><array><string>${TEAM_PREFIX}.${BUNDLE_ID}</string></array>
  <key>get-task-allow</key><true/>
</dict></plist>
PLIST
strip -x "$APP/$APP_NAME" 2>/dev/null || true
codesign --remove-signature "$APP/$APP_NAME" 2>/dev/null || true
ldid -S"$ENTITLEMENTS" "$APP/$APP_NAME"
rm -f "$ENTITLEMENTS"
chmod +x "$APP/$APP_NAME"

echo "[6/6] Package IPA"
rm -f "$IPA"
rm -rf "$OUT/_pkg"
mkdir -p "$OUT/_pkg/Payload"
cp -R "$APP" "$OUT/_pkg/Payload/"
(cd "$OUT/_pkg" && zip -qry "$IPA" Payload)
rm -rf "$OUT/_pkg"
(cd "$ARTIFACTS" && shasum -a 256 "$(basename "$IPA")" > "$(basename "$IPA").sha256")
cp "$IPA.sha256" "$ARTIFACTS/SHA256SUMS.txt"
echo "built $IPA ($(du -h "$IPA" | cut -f1))"
cat "$IPA.sha256"
