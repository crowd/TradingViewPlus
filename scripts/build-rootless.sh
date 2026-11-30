#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-1.0.0}"
THEOS_COMMIT="8167f59de02fd32cf45b16bfcb1330dfa5c9974c"
THEOS_DIR="$ROOT/build/Theos"
ELLEKIT_LIB_DIR="$ROOT/dist/TradingViewPlus-dylib"

for command in git make xcodebuild xcrun clang ar tar python3; do
    command -v "$command" >/dev/null || { echo "Missing required command: $command" >&2; exit 1; }
done

if [[ ! -d "$THEOS_DIR/.git" ]]; then
    mkdir -p "$(dirname "$THEOS_DIR")"
    git clone --recursive https://github.com/theos/theos.git "$THEOS_DIR"
fi
if ! git -C "$THEOS_DIR" cat-file -e "$THEOS_COMMIT^{commit}" 2>/dev/null; then
    git -C "$THEOS_DIR" fetch origin "$THEOS_COMMIT"
fi
git -C "$THEOS_DIR" checkout --detach "$THEOS_COMMIT"
git -C "$THEOS_DIR" submodule update --init --recursive

"$ROOT/scripts/build-dylib.sh"

make -C "$ROOT" clean package \
    FINALPACKAGE=1 \
    PACKAGE_VERSION="$VERSION" \
    ELLEKIT_LIB_DIR="$ELLEKIT_LIB_DIR" \
    THEOS="$THEOS_DIR" \
    THEOS_MAKE_PATH="$THEOS_DIR/makefiles" \
    THEOS_BUILD_DIR="$ROOT/build/RootlessBuild" \
    THEOS_STAGING_DIR="$ROOT/build/RootlessStage" \
    THEOS_OBJ_DIR_NAME="$ROOT/build/RootlessObj"

DEB="$(python3 - "$ROOT" "$VERSION" <<'PY'
from pathlib import Path
import sys
matches = sorted(Path(sys.argv[1], "build/RootlessBuild/packages").glob(f"com.crowd.tradingviewplus_{sys.argv[2]}_iphoneos-arm64.deb"))
if len(matches) != 1:
    raise SystemExit(f"Expected one rootless package, found {len(matches)}")
print(matches[0])
PY
)"
cp "$DEB" "$ROOT/dist/TradingViewPlus-arm64.deb"

python3 - "$ROOT/dist/TradingViewPlus-arm64.deb" "$VERSION" <<'PY'
from pathlib import Path
import subprocess
import sys

package = Path(sys.argv[1])
entries = subprocess.check_output(["ar", "-t", str(package)], text=True).splitlines()
assert any(entry.startswith("control.tar") for entry in entries), entries
assert any(entry.startswith("data.tar") for entry in entries), entries
work = package.parent / "RootlessVerify"
subprocess.run(["rm", "-rf", str(work)], check=True)
work.mkdir(parents=True)
subprocess.run(["ar", "-x", str(package)], cwd=work, check=True)
control_archive = next(work.glob("control.tar*"))
data_archive = next(work.glob("data.tar*"))
control = subprocess.check_output(["tar", "-xOf", str(control_archive)], text=True)
data = subprocess.check_output(["tar", "-tf", str(data_archive)], text=True)
assert "Package: com.crowd.tradingviewplus" in control
assert f"Version: {sys.argv[2]}" in control
assert "Architecture: iphoneos-arm64" in control
assert "Depends: ellekit, firmware (>= 17.0)" in control
assert "var/jb/Library/MobileSubstrate/DynamicLibraries/TradingViewPlus.dylib" in data
assert "var/jb/Library/MobileSubstrate/DynamicLibraries/TradingViewPlus.plist" in data
assert "libellekit.dylib" not in data
subprocess.run(["tar", "-xf", str(data_archive)], cwd=work, check=True)
subprocess.run(["xcrun", "dyld_info", "-validate_only", str(work / "var/jb/Library/MobileSubstrate/DynamicLibraries/TradingViewPlus.dylib")], check=True)
print("Rootless package metadata and arm64 dylib validated")
PY
shasum -a 256 "$ROOT/dist/TradingViewPlus-arm64.deb"
echo "Built $ROOT/dist/TradingViewPlus-arm64.deb"
