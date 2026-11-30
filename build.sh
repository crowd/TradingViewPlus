#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build/TradingViewPlus"
DIST="$ROOT/dist"
ELLEKIT_COMMIT="1017a0d09606ea49ba8bc4d6cccc530d372e640e"
INSERT_DYLIB_COMMIT="3c2593b753eb7c7648abf398402b1c89c0dd5cff"

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: $0 /path/to/decrypted-tradingview.ipa [/path/to/output.ipa]" >&2
    exit 2
fi

INPUT="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
OUTPUT="${2:-$DIST/TradingViewPlus-2.144.1-adhoc.ipa}"
if [[ "$OUTPUT" != /* ]]; then
    OUTPUT="$PWD/$OUTPUT"
fi

for command in git unzip zip xcodebuild xcrun clang codesign install_name_tool plutil python3 otool nm; do
    command -v "$command" >/dev/null || { echo "Missing required command: $command" >&2; exit 1; }
done

if [[ ! -d "$ROOT/vendor/ElleKit/.git" ]]; then
    mkdir -p "$ROOT/vendor"
    git clone --no-checkout --filter=blob:none https://github.com/tealbathingsuit/ellekit.git "$ROOT/vendor/ElleKit"
fi
if ! git -C "$ROOT/vendor/ElleKit" cat-file -e "$ELLEKIT_COMMIT^{commit}" 2>/dev/null; then
    git -C "$ROOT/vendor/ElleKit" fetch origin "$ELLEKIT_COMMIT"
fi
git -C "$ROOT/vendor/ElleKit" checkout --detach "$ELLEKIT_COMMIT"

if [[ ! -d "$ROOT/tools/src/insert_dylib/.git" ]]; then
    mkdir -p "$ROOT/tools/src"
    git clone --no-checkout --filter=blob:none https://github.com/tyilo/insert_dylib.git "$ROOT/tools/src/insert_dylib"
fi
if [[ "$(git -C "$ROOT/tools/src/insert_dylib" rev-parse HEAD)" != "$INSERT_DYLIB_COMMIT" ]]; then
    git -C "$ROOT/tools/src/insert_dylib" fetch origin "$INSERT_DYLIB_COMMIT"
    git -C "$ROOT/tools/src/insert_dylib" checkout --detach "$INSERT_DYLIB_COMMIT"
fi

mkdir -p "$BUILD" "$DIST"
xcrun --sdk macosx clang -O2 -Wall -Wextra \
    "$ROOT/tools/src/insert_dylib/insert_dylib/main.c" \
    -o "$ROOT/tools/insert_dylib"

xcodebuild -quiet \
    -project "$ROOT/vendor/ElleKit/ellekit.xcodeproj" \
    -scheme ellekit \
    -configuration Release \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$ROOT/build/ElleKitDerived" \
    ARCHS=arm64 \
    ONLY_ACTIVE_ARCH=YES \
    IPHONEOS_DEPLOYMENT_TARGET=17.0 \
    CODE_SIGNING_ALLOWED=NO \
    ENABLE_USER_SCRIPT_SANDBOXING=NO \
    build

ELLEKIT_PRODUCT="$ROOT/build/ElleKitDerived/Build/Products/Release-iphoneos/libellekit.dylib"
FRAMEWORKS="$BUILD/Frameworks"
mkdir -p "$FRAMEWORKS"
cp "$ELLEKIT_PRODUCT" "$FRAMEWORKS/libellekit.dylib"
install_name_tool -id '@rpath/libellekit.dylib' "$FRAMEWORKS/libellekit.dylib"
cp "$ROOT/vendor/ElleKit/LICENSE" "$FRAMEWORKS/ElleKit-LICENSE.txt"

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
    -install_name '@rpath/TradingViewPlus.dylib' \
    -rpath '@executable_path/Frameworks' \
    -L "$FRAMEWORKS" \
    -l ellekit \
    -framework Foundation \
    -framework UIKit \
    -framework WebKit \
    "$ROOT/Sources/TradingViewPlus.m" \
    -o "$FRAMEWORKS/TradingViewPlus.dylib"

rm -rf "$BUILD/Payload" "$BUILD/input"
mkdir -p "$BUILD/Payload"
unzip -q "$INPUT" -d "$BUILD/input"
APP="$BUILD/Payload/tradingView.app"
if [[ ! -d "$BUILD/input/Payload/tradingView.app" ]]; then
    echo "The IPA does not contain Payload/tradingView.app" >&2
    exit 1
fi
mv "$BUILD/input/Payload/tradingView.app" "$APP"
rm -rf "$BUILD/input"

VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")"
BUILD_NUMBER="$(plutil -extract CFBundleVersion raw "$APP/Info.plist")"
BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist")"
if [[ "$VERSION" != "2.144.1" || "$BUILD_NUMBER" != "7" || "$BUNDLE_ID" != "com.tradingview.tradingviewapp" ]]; then
    echo "Unsupported app build: $BUNDLE_ID $VERSION ($BUILD_NUMBER). Expected com.tradingview.tradingviewapp 2.144.1 (7)." >&2
    exit 1
fi

# These per-product defaults cover SDK startup before the runtime preference sync.
plutil -replace FIREBASE_ANALYTICS_COLLECTION_ENABLED -bool NO "$APP/Info.plist"
plutil -replace firebase_performance_collection_enabled -bool NO "$APP/Info.plist"
cp "$ROOT/Sources/TradingViewPlusPrivacy.plist" "$APP/Settings.bundle/"
python3 - "$APP/Settings.bundle/Root.plist" <<'PY'
import plistlib
import sys
from pathlib import Path

path = Path(sys.argv[1])
root = plistlib.loads(path.read_bytes())
panes = root["PreferenceSpecifiers"]
file = "TradingViewPlusPrivacy"
if not any(pane.get("Type") == "PSChildPaneSpecifier" and pane.get("File") == file for pane in panes):
    panes.append({"Type": "PSChildPaneSpecifier", "Title": "Privacy", "File": file})
    path.write_bytes(plistlib.dumps(root, sort_keys=False))
PY

cp "$FRAMEWORKS/TradingViewPlus.dylib" "$APP/Frameworks/"
cp "$FRAMEWORKS/libellekit.dylib" "$APP/Frameworks/"
cp "$FRAMEWORKS/ElleKit-LICENSE.txt" "$APP/Frameworks/"
codesign -d --entitlements :- "$APP" > "$BUILD/tradingView.entitlements.plist" 2>/dev/null
python3 - "$APP/tradingView" '@rpath/TradingViewPlus.dylib' <<'PY'
import struct
import sys

path, load_path = sys.argv[1:]
with open(path, "rb") as binary:
    data = binary.read()
magic, cpu, _, _, ncmds, commands_size, _, _ = struct.unpack_from("<IiiIIIII", data)
if magic != 0xFEEDFACF or cpu != 0x0100000C:
    raise SystemExit("Expected a thin arm64 Mach-O executable")
offset = 32
first_section = len(data)
last_command = 0
for _ in range(ncmds):
    command, size = struct.unpack_from("<II", data, offset)
    if size < 8 or offset + size > len(data):
        raise SystemExit("Malformed Mach-O load commands")
    if command == 0x19:
        section_count = struct.unpack_from("<I", data, offset + 64)[0]
        for index in range(section_count):
            section = offset + 72 + index * 80
            file_offset = struct.unpack_from("<I", data, section + 48)[0]
            if file_offset:
                first_section = min(first_section, file_offset)
    if command == 0x2C and struct.unpack_from("<I", data, offset + 16)[0] != 0:
        raise SystemExit("The input executable is still encrypted")
    last_command = command
    offset += size
if offset != 32 + commands_size or offset > first_section:
    raise SystemExit("Malformed Mach-O header layout")
if last_command != 0x1D:
    raise SystemExit("Expected the code signature to be the final load command")
required = (24 + len(load_path.encode()) + 1 + 7) & ~7
available = first_section - offset
if available < required or any(data[offset:first_section]):
    raise SystemExit(f"Insufficient zero-filled load-command padding: need {required}, have {available}")
PY
"$ROOT/tools/insert_dylib" --strip-codesig \
    '@rpath/TradingViewPlus.dylib' \
    "$APP/tradingView" \
    "$BUILD/tradingView.patched"
mv "$BUILD/tradingView.patched" "$APP/tradingView"
chmod 0755 "$APP/tradingView"
/usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName TradingView+' "$APP/Info.plist"

sign_with_existing_entitlements() {
    local bundle="$1"
    local entitlements="$BUILD/$(basename "$bundle").entitlements.plist"
    local arguments=(--force --sign -)
    rm -f "$entitlements"
    if codesign -d --entitlements :- "$bundle" > "$entitlements" 2>/dev/null && [[ -s "$entitlements" ]]; then
        arguments+=(--entitlements "$entitlements")
    fi
    codesign "${arguments[@]}" "$bundle"
}

for library in "$APP/Frameworks/"*.dylib; do
    codesign --force --sign - "$library"
done
for framework in "$APP/Frameworks/"*.framework; do
    sign_with_existing_entitlements "$framework"
done
for extension in "$APP/PlugIns/"*.appex; do
    sign_with_existing_entitlements "$extension"
done
codesign --force --sign - --entitlements "$BUILD/tradingView.entitlements.plist" "$APP"

xcrun dyld_info -validate_only "$APP/tradingView"
xcrun dyld_info -validate_only "$APP/Frameworks/TradingViewPlus.dylib"
xcrun dyld_info -validate_only "$APP/Frameworks/libellekit.dylib"
otool -L "$APP/tradingView" | grep -F '@rpath/TradingViewPlus.dylib' >/dev/null
otool -L "$APP/Frameworks/TradingViewPlus.dylib" | grep -F '@rpath/libellekit.dylib' >/dev/null
nm -gU "$APP/Frameworks/libellekit.dylib" | grep -F '_MSHookMessageEx' >/dev/null
codesign --verify --deep --strict --verbose=2 "$APP"

mkdir -p "$(dirname "$OUTPUT")"
rm -f "$OUTPUT"
(
    cd "$BUILD"
    zip -qry "$OUTPUT" Payload
)
unzip -t "$OUTPUT" >/dev/null
shasum -a 256 "$OUTPUT"
echo "Built $OUTPUT"
