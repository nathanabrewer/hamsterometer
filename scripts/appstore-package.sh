#!/bin/zsh
# Builds the sandboxed variant and packs it as a signed installer package for
# App Store Connect.
#
#   scripts/appstore-package.sh [output.pkg]     (default build/AppStore/Hamsterometer.pkg)
#
# Needs, from the environment or the defaults below:
#   APP_PROFILE, WIDGET_PROFILE   Mac App Store provisioning profiles for the app
#                                 and the widget (default build/signing/{app,widget}.provisionprofile;
#                                 scripts/appstore.py profiles downloads them)
#   APP_IDENTITY                  SHA-1 of the Apple Distribution certificate
#   INSTALLER_IDENTITY            SHA-1 of the Mac Installer Distribution certificate
# The certificates' keys stay in the login keychain; nothing secret passes
# through this script.
set -euo pipefail
root=${0:A:h:h}
cd $root

team=2T95U247C9
app_id=com.nathanabrewer.hamsterometer
out=${1:-build/AppStore/Hamsterometer.pkg}
out=${out:A}
app_profile=${APP_PROFILE:-build/signing/app.provisionprofile}
widget_profile=${WIDGET_PROFILE:-build/signing/widget.provisionprofile}
app_identity=${APP_IDENTITY:-95068E81039A694F2C053FE184698FC641CEBF70}
installer_identity=${INSTALLER_IDENTITY:-0477A8BEB423F2176C9E34EC87C7B40ADF5FDC71}
derived=build/AppStore
stage=$derived/stage

fail() { print -u2 "appstore-package: $*"; exit 1; }
[[ -f $app_profile ]] || fail "no app profile at $app_profile (scripts/appstore.py profiles)"
[[ -f $widget_profile ]] || fail "no widget profile at $widget_profile (scripts/appstore.py profiles)"

xcodegen generate --quiet
xcodebuild -project Hamsterometer.xcodeproj -scheme Hamsterometer -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath $derived \
  CODE_SIGNING_ALLOWED=NO build -quiet

rm -rf $stage && mkdir -p $stage
ditto $derived/Build/Products/Release/Hamsterometer.app $stage/Hamsterometer.app
app=$stage/Hamsterometer.app
widget=$app/Contents/PlugIns/HamsterometerWidget.appex
cp $app_profile $app/Contents/embedded.provisionprofile
cp $widget_profile $widget/Contents/embedded.provisionprofile

# The store build's entitlements: the sandbox entitlements from the repository
# plus the application and team identifiers the provisioning profiles grant.
entitlements() {  # entitlements <source.entitlements> <bundle id> <output>
  cp $1 $3
  /usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $team.$2" \
    -c "Add :com.apple.developer.team-identifier string $team" $3
}
entitlements Widget/HamsterometerWidget.entitlements $app_id.widget $stage/widget.entitlements
entitlements App/Hamsterometer.entitlements $app_id $stage/app.entitlements

codesign --force --sign $app_identity --entitlements $stage/widget.entitlements $widget
codesign --force --sign $app_identity --entitlements $stage/app.entitlements $app
codesign --verify --deep --strict $app

mkdir -p ${out:h}
productbuild --component $app /Applications --sign $installer_identity $out
pkgutil --check-signature $out | head -3
print "Packaged $out"
