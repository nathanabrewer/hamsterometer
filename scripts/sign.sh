#!/bin/zsh
# Signs a built Hamsterometer.app (widget first, then the app) with explicit
# entitlements, so the result does not depend on Xcode's identity lookup.
#   scripts/sign.sh <Hamsterometer.app> <identity> <app-entitlements>
set -euo pipefail
app=$1
identity=$2
entitlements=$3
root=${0:A:h:h}

codesign --force --options runtime --timestamp=none --sign "$identity" \
  --entitlements "$root/Widget/HamsterometerWidget.entitlements" \
  "$app/Contents/PlugIns/HamsterometerWidget.appex"
codesign --force --options runtime --timestamp=none --sign "$identity" \
  --entitlements "$entitlements" "$app"
codesign --verify --deep --strict "$app"
echo "Signed $app"
