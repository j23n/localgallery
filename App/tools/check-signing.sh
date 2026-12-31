#!/usr/bin/env bash
# Checks what App/Signing/Signing.xcconfig makes of a team, and of none. Run
# `make project` first.
set -euo pipefail
cd "$(dirname "$0")/../.."

# check <target> <team> <sdk> <setting> <value it should have>
check() {
    local value
    value="$(xcodebuild -showBuildSettings -project LocalGallery.xcodeproj -target "$1" -sdk "$3" \
        DEVELOPMENT_TEAM="$2" 2>/dev/null | sed -n "s/^ *$4 = //p" | head -1)"
    if [[ "$value" != "$5" ]]; then
        echo "In $1 with the team '$2' on $3, $4 is '$value' instead of '$5'." >&2
        failed=1
    fi
}

failed=0
check LocalGallery "" macosx CODE_SIGN_IDENTITY "-"
check LocalGallery "" macosx CODE_SIGN_ENTITLEMENTS ""
check LocalGallery "" macosx CLOUD_CONTAINER ""
check LocalGallery "" iphoneos CLOUD_CONTAINER ""
check LocalGallery ABCDE12345 macosx CODE_SIGN_IDENTITY "Apple Development"
check LocalGallery ABCDE12345 macosx CODE_SIGN_ENTITLEMENTS "App/Signing/Mac.entitlements"
check LocalGallery ABCDE12345 macosx CLOUD_CONTAINER "iCloud.com.j23n.localgallery"
check LocalGallery ABCDE12345 iphoneos CODE_SIGN_ENTITLEMENTS "App/Signing/iPhone.entitlements"
check LocalGallery ABCDE12345 iphoneos CLOUD_CONTAINER "iCloud.com.j23n.localgallery"

for target in LocalGallery LocalGalleryWidgets; do
    check "$target" "" macosx APP_GROUP ""
    check "$target" "" macosx WIDGETS_KEYCHAIN ""
    check "$target" ABCDE12345 macosx APP_GROUP "group.com.j23n.localgallery.next"
    check "$target" ABCDE12345 iphoneos WIDGETS_KEYCHAIN "ABCDE12345.com.j23n.localgallery.next.widgets"
done
check LocalGallery "" macosx PEOPLE_APP_GROUP ""
check LocalGallery "" iphoneos PEOPLE_KEYCHAIN ""
check LocalGallery ABCDE12345 macosx PEOPLE_APP_GROUP "group.com.j23n.people.pellicola"
check LocalGallery ABCDE12345 iphoneos PEOPLE_KEYCHAIN "ABCDE12345.com.j23n.people.pellicola"
check LocalGalleryWidgets "" macosx CODE_SIGN_ENTITLEMENTS "App/Signing/TestWidgets.entitlements"
check LocalGalleryWidgets "" iphoneos CODE_SIGN_ENTITLEMENTS ""
check LocalGalleryWidgets ABCDE12345 macosx CODE_SIGN_ENTITLEMENTS "App/Signing/MacWidgets.entitlements"
check LocalGalleryWidgets ABCDE12345 iphoneos CODE_SIGN_ENTITLEMENTS "App/Signing/iPhoneWidgets.entitlements"

check LocalGalleryFiles "" iphoneos APP_GROUP ""
check LocalGalleryFiles "" iphoneos CODE_SIGN_ENTITLEMENTS ""
check LocalGalleryFiles ABCDE12345 iphoneos APP_GROUP "group.com.j23n.localgallery.next"
check LocalGalleryFiles ABCDE12345 iphoneos CODE_SIGN_ENTITLEMENTS "App/Signing/iPhoneFiles.entitlements"
exit "$failed"
