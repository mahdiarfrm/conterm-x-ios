#!/usr/bin/env bash
# The built-in Tailscale: Go code of conterm-x, built there with a Go of its
# own, and put into Vendor/ for device, simulator and Mac Catalyst.
# CONTERM_X is the folder of that repository, by default next to this one.
#   scripts/build-tailnet.sh           builds it
#   scripts/build-tailnet.sh vendor    takes what is built there already
#   scripts/build-tailnet.sh licences  writes the notices of what is in it
set -euo pipefail
cd "$(dirname "$0")/.."
X=${CONTERM_X:-$PWD/../conterm-x}; B=$X/.build-tailnet; FW=Vendor/cxtailnet.xcframework
[[ -f $X/scripts/build-tailnet.sh ]] || { echo "set CONTERM_X to a folder with conterm-x"; exit 2; }
if [[ ${1:-} == licences ]]; then exec python3 -I scripts/tailnet-licences.py "$X"; fi
[[ ${1:-} == vendor ]] || bash "$X/scripts/build-tailnet.sh" ios-arm64 ios-sim-arm64 catalyst-arm64
mkdir -p Vendor; rm -rf Vendor/cxtailnet.xcframework
xcodebuild -create-xcframework -library "$B/ios-arm64/libcxtailnet.a" -library "$B/ios-sim-arm64/libcxtailnet.a" \
    -library "$B/catalyst-arm64/libcxtailnet.a" -output $FW > /dev/null
echo "OK: $FW"
