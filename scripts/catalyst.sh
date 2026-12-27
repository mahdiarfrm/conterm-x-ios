#!/usr/bin/env bash
# Builds for Mac Catalyst without Xcode's help: there it runs on a Mac with no
# simulator, and next to a server on the same machine.
#   scripts/catalyst.sh app     build/catalyst/ContermX.app
#   scripts/catalyst.sh test    build/catalyst/tests, which scripts/test.sh runs
# FAKE=1 puts the tests' stand-in in the place of the Tailscale library.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=build/catalyst; mkdir -p $OUT/lib
SDK=$(xcrun --sdk macosx --show-sdk-path); IOS=$SDK/System/iOSSupport
for l in GhosttyKit ssh2 ssl crypto; do
    from=$(ls Vendor/$l.xcframework/ios-arm64/*.a); to=$OUT/lib/lib$l.a
    [[ $to -nt $from ]] && continue
    d=$(mktemp -d $OUT/objects.XXXX)
    python3 scripts/retag.py "$from" "$d"
    libtool -static -o $to "$d"/*.o 2>&1 | grep -v 'no symbols' || true
    find "$d" -name '*.o' -delete; rmdir "$d"
done
NODE=(Vendor/cxtailnet.xcframework/ios-arm64-maccatalyst/libcxtailnet.a -framework Security)
[[ -z ${FAKE:-} ]] || NODE=(-D FAKE_TAILNET)
setting() { sed -n "s/.*$1 = \(.*\);/\1/p" ContermX.xcodeproj/project.pbxproj | head -1; }
build() { # output, then sources
    local to=$1; shift
    xcrun swiftc -swift-version 6 -D DEBUG ${OPT:--Onone} -j 5 -module-name ContermX -target arm64-apple-ios26.0-macabi -sdk "$SDK" \
        -Fsystem $IOS/System/Library/Frameworks -I $IOS/usr/lib/swift -L $IOS/usr/lib/swift -Xcc -I$IOS/usr/include \
        -import-objc-header Sources/Terminal/Bridging.h -Xcc -IVendor/include -Xcc -IVendor/GhosttyKit.xcframework/ios-arm64/Headers \
        "$@" "${NODE[@]}" -L$OUT/lib -lGhosttyKit -lssh2 -lssl -lcrypto -lc++ -lresolv \
        -framework Metal -framework QuartzCore -framework CoreText -framework IOSurface -framework UIKit -o "$to"
}
case "${1:-app}" in
test) build $OUT/tests $(find Sources Live -name '*.swift' ! -name ContermXApp.swift) Tests/*.swift ;;
app)
    A=$OUT/ContermX.app/Contents; mkdir -p $A/MacOS
    build $A/MacOS/ContermX $(find Sources Live -name '*.swift') ${FAKE:+Tests/FakeTailnet.swift}
    cat > $A/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.conterm-x.ios.catalyst</string><key>CFBundleExecutable</key><string>ContermX</string>
<key>CFBundleName</key><string>Conterm X</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$(setting MARKETING_VERSION)</string><key>CFBundleVersion</key><string>$(setting CURRENT_PROJECT_VERSION)</string>
<key>NSCameraUsageDescription</key><string>To scan the code that adds a computer.</string>
<key>NSPhotoLibraryAddUsageDescription</key><string>To save a picture that a computer sent you.</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/><key>NSAllowsLocalNetworking</key><true/></dict>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array><key>LSMinimumSystemVersion</key><string>26.0</string>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/><key>UISceneConfigurations</key><dict/></dict>
</dict></plist>
P
    mkdir -p $A/Resources
    xcrun actool Resources/Assets.xcassets --compile $A/Resources --platform macosx --ui-framework-family uikit --minimum-deployment-target 26.0 \
        --app-icon AppIcon --output-partial-info-plist $OUT/icon.plist > /dev/null
    codesign -fs - $OUT/ContermX.app 2> /dev/null ;;
esac
