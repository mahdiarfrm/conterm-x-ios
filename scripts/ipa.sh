#!/bin/bash
# Builds dist/ContermX-unsigned.ipa: a Release build for devices, without a
# signature. Whoever installs it signs it.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="ContermX-unsigned.ipa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/contermx-ipa.XXXXXX")"
trap '/bin/rm -rf "$WORK"' EXIT

if ! xcodebuild -project ContermX.xcodeproj -scheme ContermX -configuration Release \
    -sdk iphoneos -derivedDataPath "$WORK/dd" CODE_SIGNING_ALLOWED=NO build > "$WORK/log" 2>&1; then
    grep -E 'error:' "$WORK/log" >&2 || tail -30 "$WORK/log" >&2
    exit 1
fi

mkdir "$WORK/Payload"
cp -R "$WORK/dd/Build/Products/Release-iphoneos/ContermX.app" "$WORK/Payload/"
# Only an archive strips by itself. The symbols hold the paths of the sources.
xcrun strip -Sx "$WORK/Payload/ContermX.app/ContermX" "$WORK/Payload/ContermX.app/PlugIns/ContermXLive.appex/ContermXLive"
(cd "$WORK" && zip -qry "$NAME" Payload)

# Nothing of the Mac it was built on may be in it. Read from the package
# itself, so that what is checked is what is handed out.
python3 -I - "$WORK/$NAME" "$(id -un)" <<'PY'
import sys, zipfile
package, user = zipfile.ZipFile(sys.argv[1]), sys.argv[2].lower().encode()
if package.testzip(): sys.exit("The package is damaged.")
found = []
for name in package.namelist():
    data = package.read(name)
    if b"/Users/" in data: found.append(f"{name}: a path under /Users/")
    if user in data.lower() or user in name.lower().encode(): found.append(f"{name}: the account name")
if found: sys.exit("Not packaged, it would give away:\n  " + "\n  ".join(found))
PY

mkdir -p dist
mv -f "$WORK/$NAME" "dist/$NAME"
echo "dist/$NAME"
