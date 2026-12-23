#!/usr/bin/env bash
# Checks what App/Signing/Signing.xcconfig makes of a team, and of none. Run
# `xcodegen` in the repository's folder first.
set -euo pipefail
cd "$(dirname "$0")/../.."

# check <team> <sdk> <setting> <value it should have>
check() {
    local value
    value="$(xcodebuild -showBuildSettings -project LocalGallery.xcodeproj -target LocalGallery -sdk "$2" \
        DEVELOPMENT_TEAM="$1" 2>/dev/null | sed -n "s/^ *$3 = //p" | head -1)"
    if [[ "$value" != "$4" ]]; then
        echo "With the team '$1' on $2, $3 is '$value' instead of '$4'." >&2
        failed=1
    fi
}

failed=0
check "" macosx CODE_SIGN_IDENTITY "-"
check "" macosx CODE_SIGN_ENTITLEMENTS ""
check "" macosx CLOUD_CONTAINER ""
check "" iphoneos CLOUD_CONTAINER ""
check ABCDE12345 macosx CODE_SIGN_IDENTITY "Apple Development"
check ABCDE12345 macosx CODE_SIGN_ENTITLEMENTS "App/Signing/Mac.entitlements"
check ABCDE12345 macosx CLOUD_CONTAINER "iCloud.com.j23n.localgallery"
check ABCDE12345 iphoneos CODE_SIGN_ENTITLEMENTS "App/Signing/iPhone.entitlements"
check ABCDE12345 iphoneos CLOUD_CONTAINER "iCloud.com.j23n.localgallery"
exit "$failed"
