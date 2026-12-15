#!/usr/bin/env bash
# [INPUT]: 依赖 xcodebuild、create-dmg、钥匙串里的 Developer ID Application 证书（团队 BRCU3DPFH4）、
#          notarytool 钥匙串配置 notary、Rockshot/Rockshot.entitlements、assets/dmg-background.tiff。
# [OUTPUT]: .build/release-local/Rockshot-v<版本>.dmg 与 .sha256：universal（arm64 + x86_64）、已签名、已公证、已装订。
# [POS]: scripts/ 的本机发版入口。CI 没有签名密钥，正式包只能在本机出。
#        签名顺序与 .github/workflows/release-publish.yml 一致；install_local.sh 只编本机架构，不能用来发版。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
#
# 用法: scripts/release-local.sh [--skip-notarize]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

TEAM_ID="BRCU3DPFH4"
NOTARY_PROFILE="notary"
OUT_DIR=".build/release-local"
# 放在 ~/Library/Caches 避免仓库位于 ~/Documents 时被 macOS TCC 挂起 Xcode 后台插件/归档服务
DERIVED_DATA="${ROCKSHOT_RELEASE_DERIVED_DATA:-$HOME/Library/Caches/rockshot-release-derived-data}"
ARCHIVE="$DERIVED_DATA/Rockshot.xcarchive"
APP="$OUT_DIR/stage/Rockshot.app"
SKIP_NOTARIZE=0
[[ "${1:-}" == "--skip-notarize" ]] && SKIP_NOTARIZE=1

SIGN_IDENTITY=$(security find-identity -v -p codesigning | grep "Developer ID Application" | grep "$TEAM_ID" | head -1 | sed 's/.*"\(.*\)".*/\1/')
[[ -n "$SIGN_IDENTITY" ]] || { echo "error: 钥匙串里没有团队 $TEAM_ID 的 Developer ID Application 证书" >&2; exit 1; }
command -v create-dmg >/dev/null || { echo "error: 先 brew install create-dmg" >&2; exit 1; }

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/stage"

# ------------------------------------------------------------
# 1. 归档 universal 包。ONLY_ACTIVE_ARCH=NO 且不指定 -destination arch，才会同时编 arm64 与 x86_64。
# ------------------------------------------------------------
echo "==> Archiving universal Release"
xcodebuild -project Rockshot.xcodeproj -scheme Rockshot -configuration Release \
  -destination "generic/platform=macOS" \
  -derivedDataPath "$DERIVED_DATA" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
  archive -archivePath "$ARCHIVE" -quiet
ditto "$ARCHIVE/Products/Applications/Rockshot.app" "$APP"

for bin in "$APP/Contents/MacOS/Rockshot" "$APP/Contents/Helpers/rockshot"; do
  archs=$(lipo -archs "$bin")
  for want in x86_64 arm64; do
    grep -qw "$want" <<<"$archs" || { echo "error: $bin 缺少 $want（现有: $archs）" >&2; exit 1; }
  done
  echo "    $bin: $archs"
done
bash scripts/check-runtime-weak-imports.sh "$APP"

# ------------------------------------------------------------
# 2. 由内向外签名。Sparkle 组件必须带时间戳的 Developer ID 签名，否则公证失败。
#    主程序用仓库里的 entitlements，不带 get-task-allow。
# ------------------------------------------------------------
echo "==> Signing with $SIGN_IDENTITY"
xattr -rc "$APP"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
sign() { codesign --force --sign "$SIGN_IDENTITY" -o runtime --timestamp "$@"; }
sign "$SPARKLE/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
sign "$SPARKLE/Autoupdate"
sign "$SPARKLE/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign "$APP/Contents/Helpers/rockshot"

BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")
ENTITLEMENTS="$OUT_DIR/entitlements.plist"
sed "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/g" Rockshot/Rockshot.entitlements > "$ENTITLEMENTS"
sign --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict "$APP"

# ------------------------------------------------------------
# 2.5 先公证并装订 .app，确保 DMG 内与 BinaryDelta 更新包都携带离线公证票据。
# ------------------------------------------------------------
if [[ $SKIP_NOTARIZE -eq 0 ]]; then
  echo "==> Notarizing Rockshot.app"
  APP_ZIP="$OUT_DIR/Rockshot-app.zip"
  ditto -c -k --keepParent "$APP" "$APP_ZIP"
  app_notary_out=$(xcrun notarytool submit "$APP_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) || true
  printf '%s\n' "$app_notary_out"
  if ! grep -q "status: Accepted" <<<"$app_notary_out"; then
    sub_id=$(awk '/id:/{print $2; exit}' <<<"$app_notary_out" || true)
    [[ -n "$sub_id" ]] && xcrun notarytool log "$sub_id" --keychain-profile "$NOTARY_PROFILE" || true
    echo "error: Rockshot.app 公证未通过" >&2
    exit 1
  fi
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl -a -t exec -vv "$APP"
  rm -f "$APP_ZIP"
fi

# ------------------------------------------------------------
# 3. DMG。窗口与图标坐标和 scripts/dmg/render-background.swift 的画布绑定。
# ------------------------------------------------------------
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="$OUT_DIR/Rockshot-v$VERSION.dmg"
echo "==> Creating $DMG"
create-dmg \
  --volname "Rockshot" \
  --background "assets/dmg-background.tiff" \
  --window-size 660 440 \
  --icon-size 120 \
  --text-size 12 \
  --icon "Rockshot.app" 180 150 \
  --app-drop-link 480 150 \
  --no-internet-enable \
  "$DMG" "$APP"
codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"

# ------------------------------------------------------------
# 4. DMG 公证、装订、校验。
# ------------------------------------------------------------
if [[ $SKIP_NOTARIZE -eq 0 ]]; then
  echo "==> Notarizing $DMG"
  dmg_notary_out=$(xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) || true
  printf '%s\n' "$dmg_notary_out"
  if ! grep -q "status: Accepted" <<<"$dmg_notary_out"; then
    sub_id=$(awk '/id:/{print $2; exit}' <<<"$dmg_notary_out" || true)
    [[ -n "$sub_id" ]] && xcrun notarytool log "$sub_id" --keychain-profile "$NOTARY_PROFILE" || true
    echo "error: $DMG 公证未通过" >&2
    exit 1
  fi
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl -a -t open --context context:primary-signature -vv "$DMG"
fi

shasum -a 256 "$DMG" | awk '{print $1}' > "$DMG.sha256"

# ------------------------------------------------------------
# 5. 可选生成 Sparkle 二进制增量包（.delta），让已装老版的用户免下整包。
# ------------------------------------------------------------
SPARKLE_BIN="$DERIVED_DATA/SourcePackages/artifacts/sparkle/Sparkle/bin"
PREV_APP="${PREV_APP_PATH:-/Applications/Rockshot.app}"
if [[ -d "$PREV_APP" && -x "$SPARKLE_BIN/BinaryDelta" ]]; then
  OLD_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PREV_APP/Contents/Info.plist" 2>/dev/null || echo "")
  NEW_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist" 2>/dev/null || echo "")
  if [[ -n "$OLD_BUILD" && -n "$NEW_BUILD" && "$OLD_BUILD" != "$NEW_BUILD" ]]; then
    DELTA="$OUT_DIR/Rockshot-${OLD_BUILD}-to-${NEW_BUILD}.delta"
    echo "==> Generating Sparkle BinaryDelta ($OLD_BUILD -> $NEW_BUILD)"
    if "$SPARKLE_BIN/BinaryDelta" create "$PREV_APP" "$APP" "$DELTA"; then
      echo "    Delta size: $(du -h "$DELTA" | cut -f1) (fromVersion=$OLD_BUILD)"
    else
      rm -f "$DELTA"
      echo "    warning: BinaryDelta skipped"
    fi
  fi
fi

echo "==> Done: $DMG ($(du -h "$DMG" | cut -f1)), sha256 $(cat "$DMG.sha256")"
