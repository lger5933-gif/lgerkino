#!/usr/bin/env bash
# Xcode post-build script for Lgerkino: embeds NodeMobile.framework (for iOS arm64 / Simulator)
# and the NodeHost CatPawOpen runtime scripts into Lgerkino.app.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"

case "${PLATFORM_NAME:-}" in
  iphoneos)
    SLICES="ios-arm64"
    ;;
  iphonesimulator)
    SLICES="ios-arm64-simulator ios-arm64_x86_64-simulator"
    ;;
  *)
    SLICES=""
    ;;
esac

if [ -n "$SLICES" ]; then
  if ! bash "$REPO_ROOT/scripts/fetch_node_mobile.sh"; then
    if [ "${CONFIGURATION:-Debug}" = "Release" ]; then
      echo "error: Failed to fetch NodeMobile.xcframework required for Release build." >&2
      exit 1
    fi
    echo "warning: Could not fetch NodeMobile.xcframework; building Debug without embedded Node runtime."
  fi
fi

FRAMEWORK_SRC=""
for SLICE in $SLICES; do
  CANDIDATE="$REPO_ROOT/ios/build/NodeMobile/NodeMobile.xcframework/$SLICE/NodeMobile.framework"
  if [ -d "$CANDIDATE" ]; then
    FRAMEWORK_SRC="$CANDIDATE"
    break
  fi
done

# Always embed NodeHost JS runner scripts
NODE_HOST_SRC="$REPO_ROOT/ios/Lgerkino/Resources/NodeHost"
if [ -d "$NODE_HOST_SRC" ]; then
  mkdir -p "$APP_BUNDLE/NodeHost"
  rsync -a --delete --exclude "PrivacyInfo.xcprivacy" "$NODE_HOST_SRC/" "$APP_BUNDLE/NodeHost/"
fi

if [ -z "$FRAMEWORK_SRC" ]; then
  echo "warning: No matching NodeMobile.framework slice found for PLATFORM_NAME=${PLATFORM_NAME:-unknown}."
  exit 0
fi

if [ -f "$REPO_ROOT/ios/build/NodeMobile/LICENSE.node" ]; then
  cp "$REPO_ROOT/ios/build/NodeMobile/LICENSE.node" "$APP_BUNDLE/NodeHost/LICENSE.node"
fi

DEST_FW="$APP_BUNDLE/Frameworks/NodeMobile.framework"
mkdir -p "$APP_BUNDLE/Frameworks"
rsync -a --delete --exclude Headers --exclude Modules "$FRAMEWORK_SRC/" "$DEST_FW/"

if [ -f "$NODE_HOST_SRC/PrivacyInfo.xcprivacy" ]; then
  cp "$NODE_HOST_SRC/PrivacyInfo.xcprivacy" "$DEST_FW/PrivacyInfo.xcprivacy"
fi

if [ "${CODE_SIGNING_ALLOWED:-NO}" = "YES" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
  /usr/bin/codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" \
    --timestamp=none --preserve-metadata=identifier,entitlements,flags \
    --generate-entitlement-der "$DEST_FW"
fi

echo "Embedded NodeMobile.framework (${PLATFORM_NAME:-unknown}) and NodeHost into $APP_BUNDLE"
