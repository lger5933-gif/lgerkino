#!/usr/bin/env bash
# Downloads and SHA-256 verifies the MIT-licensed prebuilt NodeMobile.xcframework
# (Node.js 26 LTS compiled without JIT for iOS arm64 & iOS Simulator) so Lgerkino
# can execute CatPawOpen (.js.md5 / index.js) spider bundles natively on-device.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="26.13.0"
RELEASE="v26.13.0-tvbox.2"
ARCHIVE_SHA256="1cefe7a6d9ab7216236b733456e70067a488e0d2cc80e37aa85c56a7f9b0d667"
LICENSE_SHA256="12d632aa78f637d8c899f19d4549538c477b6df3836fe86731cd821f750abac8"

OUT_DIR="$REPO_ROOT/ios/build/NodeMobile"
CACHE_ROOT="${LGERKINO_CACHE_DIR:-$HOME/Library/Caches/lgerkino-nodejs-mobile}"
CACHE_DIR="$CACHE_ROOT/$RELEASE"

link_output() {
  local target="$1"
  if [ "$(readlink "$OUT_DIR" 2>/dev/null || true)" = "$target" ]; then
    return 0
  fi
  mkdir -p "$(dirname "$OUT_DIR")"
  rm -rf "$OUT_DIR"
  ln -s "$target" "$OUT_DIR" 2>/dev/null || [ "$(readlink "$OUT_DIR" 2>/dev/null || true)" = "$target" ]
}

if [ -n "${NODE_MOBILE_DIR:-}" ]; then
  CUSTOM_DIR="$(cd "$NODE_MOBILE_DIR" && pwd)"
  if [ ! -d "$CUSTOM_DIR/NodeMobile.xcframework" ]; then
    echo "error: NODE_MOBILE_DIR ($CUSTOM_DIR) does not contain NodeMobile.xcframework" >&2
    exit 1
  fi
  link_output "$CUSTOM_DIR"
  echo "nodejs-mobile: using local framework at $CUSTOM_DIR"
  exit 0
fi

if [ "$(cat "$CACHE_DIR/VERSION" 2>/dev/null || true)" != "$RELEASE" ] || [ ! -d "$CACHE_DIR/NodeMobile.xcframework" ]; then
  echo "nodejs-mobile: downloading prebuilt $RELEASE..."
  mkdir -p "$CACHE_ROOT"
  TMP_DIR="$(mktemp -d "$CACHE_ROOT/.dl.XXXXXX")"
  trap 'rm -rf "$TMP_DIR"' EXIT

  BASE_URL="https://github.com/jo32/nodejs-mobile/releases/download/$RELEASE"
  curl -fsSL --retry 3 -o "$TMP_DIR/apple.zip" "$BASE_URL/nodejs-mobile-v$VERSION-apple.zip"
  echo "$ARCHIVE_SHA256  $TMP_DIR/apple.zip" | shasum -a 256 -c - >/dev/null

  curl -fsSL --retry 3 -o "$TMP_DIR/LICENSE" "$BASE_URL/LICENSE"
  echo "$LICENSE_SHA256  $TMP_DIR/LICENSE" | shasum -a 256 -c - >/dev/null

  mkdir -p "$TMP_DIR/stage"
  unzip -q "$TMP_DIR/apple.zip" 'NodeMobile.xcframework/*' -d "$TMP_DIR/stage"
  cp "$TMP_DIR/LICENSE" "$TMP_DIR/stage/LICENSE.node"
  echo "$RELEASE" > "$TMP_DIR/stage/VERSION"

  rm -rf "$CACHE_DIR"
  mv "$TMP_DIR/stage" "$CACHE_DIR"
fi

link_output "$CACHE_DIR"
echo "nodejs-mobile: ready ($RELEASE) -> $OUT_DIR"
