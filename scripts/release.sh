#!/usr/bin/env bash
# Builds a release of Purr: signed app, drag-to-install DMG, zip and checksums.
#
#   make release                       # build into dist/
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" make release
#   NOTARY_PROFILE=purr-notary make release     # also notarize + staple
#
# Signing:
#   - If SIGN_IDENTITY is set, that identity is used.
#   - Otherwise the first "Developer ID Application" identity in the keychain is used.
#   - Otherwise the app is signed ad hoc. That runs on this Mac, but other Macs
#     will block it until the user right-clicks → Open (or runs
#     `xattr -dr com.apple.quarantine /Applications/Purr.app`).
#
# Notarization requires a Developer ID Application certificate and a notary profile:
#   xcrun notarytool store-credentials purr-notary \
#     --apple-id you@example.com --team-id TEAMID --password <app-specific-password>
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME=Purr
PROJECT=Purr.xcodeproj
DERIVED=.build-release
DIST=dist

VERSION=$(xcodebuild -project "$PROJECT" -scheme "$APP_NAME" -configuration Release \
  -derivedDataPath "$DERIVED" -showBuildSettings 2>/dev/null | awk -F' = ' '/ MARKETING_VERSION /{print $2; exit}')
BUILD=$(xcodebuild -project "$PROJECT" -scheme "$APP_NAME" -configuration Release \
  -derivedDataPath "$DERIVED" -showBuildSettings 2>/dev/null | awk -F' = ' '/ CURRENT_PROJECT_VERSION /{print $2; exit}')
[[ -n "$VERSION" ]] || { echo "Could not read MARKETING_VERSION" >&2; exit 1; }

echo "==> Building $APP_NAME $VERSION ($BUILD)"
if [[ "${SKIP_BUILD:-0}" != "1" || ! -d "$DERIVED/Build/Products/Release/$APP_NAME.app" ]]; then
  xcodebuild -project "$PROJECT" -scheme "$APP_NAME" -configuration Release \
    -derivedDataPath "$DERIVED" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO clean build -quiet
fi

rm -rf "$DIST"
mkdir -p "$DIST"
STAGE="$DIST/stage"
mkdir -p "$STAGE"
ditto "$DERIVED/Build/Products/Release/$APP_NAME.app" "$STAGE/$APP_NAME.app"
APP="$STAGE/$APP_NAME.app"

if [[ -n "${PURR_FEED_KEY_FILE:-}" ]]; then
  FEED_KEY=$(swift scripts/update-feed.swift "$PURR_FEED_KEY_FILE")
  /usr/libexec/PlistBuddy -c "Delete :PurrFeedPublicKey" "$APP/Contents/Info.plist" >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c "Add :PurrFeedPublicKey string $FEED_KEY" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Delete :PurrFeedURL" "$APP/Contents/Info.plist" >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c "Add :PurrFeedURL string https://github.com/Stijnus/purr/releases/latest/download/feed.json" "$APP/Contents/Info.plist"
fi

# --- Sign -----------------------------------------------------------------
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITY=$(security find-identity -v -p codesigning \
    | awk -F'"' '/Developer ID Application/{print $2; exit}')
fi
if [[ -z "$IDENTITY" ]]; then
  IDENTITY=$(security find-identity -v -p codesigning \
    | awk -F'"' '/Apple Development/{print $2; exit}')
fi

if [[ -n "$IDENTITY" && "$IDENTITY" == *"Developer ID Application"* ]]; then
  echo "==> Signing with: $IDENTITY (hardened runtime)"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
  SIGNED=developer-id
elif [[ -n "$IDENTITY" && "$IDENTITY" == *"Apple Development"* ]]; then
  echo "==> Signing with: $IDENTITY (stable local/personal identity)"
  codesign --force --sign "$IDENTITY" "$APP"
  SIGNED=apple-development
elif [[ -n "$IDENTITY" ]]; then
  echo "Signing identity must be a Developer ID Application or Apple Development certificate: $IDENTITY" >&2
  exit 1
else
  echo "==> No Developer ID or Apple Development identity found — signing ad hoc"
  echo "WARNING: An ad hoc signature is tied to this exact build. Full Disk Access must be removed and granted again after every update. Use a Developer ID Application or Apple Development certificate so permissions survive updates." >&2
  codesign --force --sign - "$APP"
  SIGNED=adhoc
fi
codesign --verify --deep --strict --verbose=2 "$APP"
if [[ "$SIGNED" == developer-id ]]; then
  if ! codesign -dv --verbose=4 "$APP" 2>&1 | grep -q 'Authority=Developer ID Application'; then
    echo "Signed app does not have a Developer ID Application authority." >&2
    exit 1
  fi
  if ! codesign -dv --verbose=4 "$APP" 2>&1 | grep -q 'flags=.*runtime'; then
    echo "Signed app does not have the hardened runtime flag." >&2
    exit 1
  fi
fi

# --- DMG ------------------------------------------------------------------
DMG="$DIST/$APP_NAME-$VERSION.dmg"
echo "==> Creating $DMG"
ln -s /Applications "$STAGE/Applications"
cp "$APP/Contents/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
SetFile -c icnC "$STAGE/.VolumeIcon.icns" 2>/dev/null || true

RW_DMG="$DIST/rw.dmg"
hdiutil create -quiet -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" \
  -fs HFS+ -format UDRW -ov "$RW_DMG"
# Turn on the custom volume icon.
MOUNT=$(hdiutil attach -quiet -nobrowse -noverify -noautoopen "$RW_DMG" \
  | awk -F'\t' '/\/Volumes\//{print $NF; exit}')
if [[ -z "$MOUNT" ]]; then
  MOUNT=$(hdiutil info | awk -F'\t' -v n="/Volumes/$APP_NAME $VERSION" '$NF==n{print $NF; exit}')
fi
SetFile -a C "$MOUNT" 2>/dev/null || true
hdiutil detach -quiet "$MOUNT"
hdiutil convert -quiet "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -f "$RW_DMG"

if [[ "$SIGNED" == developer-id ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"
fi

# --- Notarize -------------------------------------------------------------
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  if [[ "$SIGNED" != developer-id ]]; then
    echo "NOTARY_PROFILE is set but no Developer ID Application identity was used." >&2
    exit 1
  else
    echo "==> Notarizing (this can take a few minutes)"
    NOTARY_RESULT="$DIST/notary-result.json"
    if ! xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$NOTARY_RESULT"; then
      echo "notarytool submit failed." >&2
      cat "$NOTARY_RESULT" >&2 || true
      exit 1
    fi
    NOTARY_STATUS=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status", ""))' "$NOTARY_RESULT")
    echo "==> Notarization status: $NOTARY_STATUS"
    if [[ "$NOTARY_STATUS" != "Accepted" ]]; then
      cat "$NOTARY_RESULT" >&2
      echo "Apple did not accept the notarization request." >&2
      exit 1
    fi
    xcrun stapler staple "$DMG"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$DMG"
    xcrun stapler validate "$APP"
    spctl --assess --type execute --verbose=2 "$APP"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
    SIGNED=notarized
  fi
fi

# --- Zip + checksums ------------------------------------------------------
ZIP="$DIST/$APP_NAME-$VERSION.zip"
# Fettle 1.5.x's updater only accepts a top-level Fettle.app, and 1.6.0's
# only accepts Purr.app. Ship the same signed bundle under both names so
# either bootstrapper can install this release. Purr 1.6.1 and later find
# the bundle by identity and rename an installed Fettle.app after updating.
ZIP_ROOT="$DIST/zip-root"
rm -rf "$ZIP_ROOT"
mkdir -p "$ZIP_ROOT"
ditto "$APP" "$ZIP_ROOT/$APP_NAME.app"
ditto "$APP" "$ZIP_ROOT/Fettle.app"
codesign --verify --deep --strict "$ZIP_ROOT/Fettle.app"
ditto -c -k "$ZIP_ROOT" "$ZIP"
rm -rf "$ZIP_ROOT"
rm -rf "$STAGE"
(cd "$DIST" && shasum -a 256 "$APP_NAME-$VERSION.dmg" "$APP_NAME-$VERSION.zip" > SHA256SUMS.txt)

DMG_HASH=$(awk -v dmg="$APP_NAME-$VERSION.dmg" '$2 == dmg {print $1}' "$DIST/SHA256SUMS.txt")
if [[ ${#DMG_HASH} == 64 ]]; then
  cat > "$DIST/purr.rb" <<EOF
cask "purr" do
  version "$VERSION"
  sha256 "$DMG_HASH"

  url "https://github.com/Stijnus/purr/releases/download/v#{version}/Purr-#{version}.dmg"
  name "Purr"
  desc "Local-first Mac care utility: disk cleanup, space map, health monitor, uninstaller and updater"
  homepage "https://github.com/Stijnus/purr"

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "Purr.app"

  zap trash: [
    "~/Library/Application Support/Purr",
    "~/Library/Caches/com.fettle.app",
    "~/Library/Preferences/com.fettle.app.plist",
    "~/Library/Saved Application State/com.fettle.app.savedState",
  ]
end
EOF
fi

echo
if [[ -n "${PURR_FEED_KEY_FILE:-}" ]]; then
  ZIP_HASH=$(awk -v zip="$APP_NAME-$VERSION.zip" '$2 == zip {print $1}' "$DIST/SHA256SUMS.txt")
  [[ ${#ZIP_HASH} == 64 ]]
  FEED_ARGS=(
    "$PURR_FEED_KEY_FILE" "$VERSION" "$BUILD"
    "https://github.com/Stijnus/purr/releases/download/v$VERSION/$APP_NAME-$VERSION.zip"
    "$ZIP_HASH"
  )
  if [[ -n "${PURR_RELEASE_NOTES:-}" ]]; then
    FEED_ARGS+=("$PURR_RELEASE_NOTES")
  fi
  swift scripts/update-feed.swift "${FEED_ARGS[@]}" > "$DIST/feed.json"
fi
echo "Done: $APP_NAME $VERSION ($SIGNED)"
ls -lh "$DIST"
