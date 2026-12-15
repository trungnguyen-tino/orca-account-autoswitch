#!/bin/bash
# Builds "Orca-Autoswitch-<version>.dmg" (Apple silicon + Intel), signed with Developer ID and notarized,
# and publishes it as GitHub release v<version> at the current commit (must be pushed, tree clean).
# Needs a "Developer ID Application" certificate in the login keychain and a notarytool keychain
# profile: xcrun notarytool store-credentials <profile> --key AuthKey_X.p8 --key-id X --issuer <uuid>
# Usage: NOTARY_PROFILE=<profile> ./make-release.sh 1.0.0
set -euo pipefail
VERSION=${1:?usage: NOTARY_PROFILE=<profile> ./make-release.sh <version, e.g. 1.0.0>}
PROFILE=${NOTARY_PROFILE:?set NOTARY_PROFILE to a notarytool keychain profile}
IDENTITY=${SIGN_IDENTITY:-Developer ID Application}
cd "$(dirname "$0")"

git diff --quiet HEAD || { echo "Commit first: the release must match a commit" >&2; exit 1; }
COMMIT=$(git rev-parse HEAD)
git branch -r --contains "$COMMIT" | grep -q . || { echo "Push first: $COMMIT is not on GitHub" >&2; exit 1; }

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/OrcaAutoswitchMenuBar"

OUT=.build/release-dmg
STAGE="$OUT/stage"
APP="$STAGE/Orca Autoswitch.app"
DMG="$OUT/Orca-Autoswitch-$VERSION.dmg"
rm -rf "$OUT"
mkdir -p "$STAGE"
./assemble-app.sh "$BIN" "$APP" "$VERSION"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Orca Autoswitch" -srcfolder "$STAGE" -format UDZO -ov "$DMG"
codesign --sign "$IDENTITY" --timestamp "$DMG"

xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"

gh release create "v$VERSION" "$DMG" --target "$COMMIT" --title "Orca Autoswitch $VERSION" --notes "Cài: tải Orca-Autoswitch-$VERSION.dmg, kéo Orca Autoswitch vào Applications rồi mở. Cần macOS 14+ và Orca ở /Applications. Lần đầu app tự cài script + launch agent với tự đổi acc đang TẮT: bấm \"Cập nhật danh sách\" để lấy acc từ Orca, chỉnh trần rồi bật công tắc. Gỡ: nút \"Gỡ cài đặt…\" trong app."
echo "Released: v$VERSION ($DMG)"
