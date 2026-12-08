#!/usr/bin/env bash
# [INPUT]: 依赖 xcodebuild、钥匙串里的 Developer ID Application 证书（团队 BRCU3DPFH4）。
# [OUTPUT]: 用当前代码替换 /Applications/Rockshot.app 并重启；旧版先打包到 .build/app-backups/。
# [POS]: 「测试与日常同一个 app」的唯一入口。不启动 Rockshot Debug，因此不会出现两个进程抢全局快捷键。
#        同一 Bundle ID + 同一 Developer ID 签名，屏幕录制等 TCC 授权替换后仍然有效。
#        本地安装不公证、不改版本号；正式发布走 docs/RELEASES.md。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_PATH="/Applications/Rockshot.app"
BUNDLE_ID="ai.qiaomu.rockshot"
DEBUG_BUNDLE_ID="ai.qiaomu.rockshot.debug"
TEAM_ID="BRCU3DPFH4"
SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application: xiangyang qiao (${TEAM_ID})}"
# 放在 ~/Library/Caches 避免仓库位于 ~/Documents 时被 macOS TCC 挂起 Xcode 后台编译服务
DERIVED_DATA_PATH="${ROCKSHOT_LOCAL_DERIVED_DATA:-$HOME/Library/Caches/rockshot-local-release-derived-data}"
BACKUP_DIR="$ROOT_DIR/.build/app-backups"
BUILT_APP="$DERIVED_DATA_PATH/Build/Products/Release/Rockshot.app"

cd "$ROOT_DIR"

# ------------------------------------------------------------
# 1. 构建签名版
# ------------------------------------------------------------
echo "==> Building Release"
xcodebuild -project Rockshot.xcodeproj -scheme Rockshot -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath "$DERIVED_DATA_PATH" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$SIGN_IDENTITY" DEVELOPMENT_TEAM="$TEAM_ID" \
  PROVISIONING_PROFILE_SPECIFIER="" OTHER_CODE_SIGN_FLAGS="--timestamp" \
  build -quiet
codesign --verify --deep --strict "$BUILT_APP"

# ------------------------------------------------------------
# 2. 退出 Debug 版与正式版。两者同时运行时，先注册者独占全局快捷键。
# ------------------------------------------------------------
for id in "$DEBUG_BUNDLE_ID" "$BUNDLE_ID"; do
  osascript -e "quit app id \"$id\"" >/dev/null 2>&1 || true
done
sleep 1
pkill -x "Rockshot" >/dev/null 2>&1 || true
pkill -f "Rockshot Debug.app/Contents/MacOS" >/dev/null 2>&1 || true

# ------------------------------------------------------------
# 3. 备份并替换
# ------------------------------------------------------------
if [[ -d "$APP_PATH" ]]; then
  mkdir -p "$BACKUP_DIR"
  backup="$BACKUP_DIR/Rockshot-installed-$(date +%Y%m%d-%H%M%S).zip"
  ditto -c -k --keepParent "$APP_PATH" "$backup"
  echo "==> Backup: $backup"
  # 只留最近 5 份备份。
  ls -1t "$BACKUP_DIR"/Rockshot-installed-*.zip 2>/dev/null | tail -n +6 | xargs -I{} rm -f "{}"
  rm -rf "$APP_PATH"
fi
ditto "$BUILT_APP" "$APP_PATH"

# ------------------------------------------------------------
# 4. 启动
# ------------------------------------------------------------
open "$APP_PATH"
echo "==> Installed $(defaults read "$APP_PATH/Contents/Info" CFBundleShortVersionString) ($(defaults read "$APP_PATH/Contents/Info" CFBundleVersion)) to $APP_PATH"
