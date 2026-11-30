#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build/DylibRelease"
DIST="$ROOT/dist"
OUTPUT="$DIST/TradingViewPlus-dylib"
ELLEKIT_COMMIT="1017a0d09606ea49ba8bc4d6cccc530d372e640e"

for command in git xcodebuild xcrun clang install_name_tool plutil python3 zip otool nm codesign; do
    command -v "$command" >/dev/null || { echo "Missing required command: $command" >&2; exit 1; }
done

if [[ ! -d "$ROOT/vendor/ElleKit/.git" ]]; then
    mkdir -p "$ROOT/vendor"
    git clone --no-checkout --filter=blob:none https://github.com/tealbathingsuit/ellekit.git "$ROOT/vendor/ElleKit"
fi
if [[ "$(git -C "$ROOT/vendor/ElleKit" rev-parse HEAD)" != "$ELLEKIT_COMMIT" ]]; then
    git -C "$ROOT/vendor/ElleKit" fetch origin "$ELLEKIT_COMMIT"
    git -C "$ROOT/vendor/ElleKit" checkout --detach "$ELLEKIT_COMMIT"
fi

rm -rf "$BUILD" "$OUTPUT" "$DIST/TradingViewPlus-dylib.zip"
mkdir -p "$BUILD" "$OUTPUT"

xcodebuild -quiet \
    -project "$ROOT/vendor/ElleKit/ellekit.xcodeproj" \
    -scheme ellekit \
    -configuration Release \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$BUILD/ElleKitDerived" \
    ARCHS=arm64 \
    ONLY_ACTIVE_ARCH=YES \
    IPHONEOS_DEPLOYMENT_TARGET=17.0 \
    CODE_SIGNING_ALLOWED=NO \
    ENABLE_USER_SCRIPT_SANDBOXING=NO \
    build

ELLEKIT_PRODUCT="$BUILD/ElleKitDerived/Build/Products/Release-iphoneos/libellekit.dylib"
cp "$ELLEKIT_PRODUCT" "$OUTPUT/libellekit.dylib"
install_name_tool -id '@rpath/libellekit.dylib' "$OUTPUT/libellekit.dylib"
cp "$ROOT/vendor/ElleKit/LICENSE" "$OUTPUT/ElleKit-LICENSE.txt"

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
xcrun --sdk iphoneos clang \
    -target arm64-apple-ios17.0 \
    -isysroot "$SDK" \
    -dynamiclib \
    -fobjc-arc \
    -fmodules \
    -O2 \
    -Wall \
    -Wextra \
    -Werror \
    -Wl,-no_adhoc_codesign \
    -install_name '@rpath/TradingViewPlus.dylib' \
    -rpath '@executable_path/Frameworks' \
    -L "$OUTPUT" \
    -l ellekit \
    -framework Foundation \
    -framework UIKit \
    -framework WebKit \
    "$ROOT/Sources/TradingViewPlus.m" \
    -o "$OUTPUT/TradingViewPlus.dylib"

codesign --remove-signature "$OUTPUT/TradingViewPlus.dylib" 2>/dev/null || true
codesign --remove-signature "$OUTPUT/libellekit.dylib" 2>/dev/null || true
if otool -l "$OUTPUT/TradingViewPlus.dylib" | grep -F LC_CODE_SIGNATURE >/dev/null || \
   otool -l "$OUTPUT/libellekit.dylib" | grep -F LC_CODE_SIGNATURE >/dev/null; then
    echo "Release artifacts must be unsigned" >&2
    exit 1
fi

xcrun dyld_info -validate_only "$OUTPUT/TradingViewPlus.dylib"
xcrun dyld_info -validate_only "$OUTPUT/libellekit.dylib"
otool -L "$OUTPUT/TradingViewPlus.dylib" | grep -F '@rpath/libellekit.dylib' >/dev/null
nm -gU "$OUTPUT/libellekit.dylib" | grep -F '_MSHookMessageEx' >/dev/null
plutil -lint "$ROOT/Sources/TradingViewPlusPrivacy.plist"

(
    cd "$DIST"
    zip -qry TradingViewPlus-dylib.zip TradingViewPlus-dylib
)
shasum -a 256 "$OUTPUT/TradingViewPlus.dylib" "$OUTPUT/libellekit.dylib" "$DIST/TradingViewPlus-dylib.zip"
echo "Built $DIST/TradingViewPlus-dylib.zip"
