#!/bin/bash
# Build, sign (ad-hoc), package and prepare OTA artifacts for JN-Router.
# Used locally for verification and by GitHub Actions (.github/workflows/release.yml).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="$(sed -nE 's/.*static let current = "([^"]+)".*/\1/p' Sources/JNCore/Models.swift | head -n 1)"
BUILD="$(sed -nE 's/.*static let build = "([^"]+)".*/\1/p' Sources/JNCore/Models.swift | head -n 1)"
if [[ -z "$VERSION" || -z "$BUILD" ]]; then
  echo "无法从 Sources/JNCore/Models.swift 读取版本号" >&2
  exit 1
fi
if [[ -n "${GITHUB_REF_NAME:-}" && "${GITHUB_REF_NAME}" == v* ]]; then
  TAG_VERSION="${GITHUB_REF_NAME#v}"
  if [[ "$TAG_VERSION" != "$VERSION" ]]; then
    echo "标签 ${GITHUB_REF_NAME} 与源码版本 ${VERSION} 不一致，请先更新 Models.swift 再打标签" >&2
    exit 1
  fi
fi

echo "==> JN-Router ${VERSION} (${BUILD})"

if [[ "${JN_SKIP_CLEAN_CHECK:-0}" != "1" ]]; then
  if [[ -n "$(git status --porcelain --untracked-files=normal)" ]]; then
    echo "工作区存在未提交改动；正式发布必须从干净的提交构建（本地测试可设置 JN_SKIP_CLEAN_CHECK=1）" >&2
    git status --short >&2
    exit 1
  fi
fi

DIST="$ROOT/dist"
rm -rf "$DIST"
mkdir -p "$DIST"
# Sign and stage outside cloud-synced folders: File Provider xattrs break codesign.
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/jn-router-package.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

# ---------------------------------------------------------------------------
# 1. Build (universal when the Xcode toolchain is available)
# ---------------------------------------------------------------------------
BIN=""
UNIVERSAL="${JN_UNIVERSAL:-auto}"
if [[ "$UNIVERSAL" == "1" ]] || { [[ "$UNIVERSAL" == "auto" ]] && xcrun --find xcbuild >/dev/null 2>&1; }; then
  echo "==> 构建通用二进制（arm64 + x86_64）"
  if swift build -c release --arch arm64 --arch x86_64 --product JN-Router; then
    BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/JN-Router"
  elif [[ "$UNIVERSAL" == "1" ]]; then
    echo "通用架构构建失败" >&2
    exit 1
  else
    echo "通用架构构建不可用，回退到当前架构" >&2
  fi
fi
if [[ -z "$BIN" || ! -f "$BIN" ]]; then
  echo "==> 构建当前架构（$(uname -m)）"
  swift build -c release --product JN-Router
  BIN="$(swift build -c release --show-bin-path)/JN-Router"
fi
echo "==> 可执行文件架构: $(lipo -archs "$BIN" 2>/dev/null || echo unknown)"

# ---------------------------------------------------------------------------
# 2. Assemble JN-Router.app
# ---------------------------------------------------------------------------
APP="$WORK_DIR/JN-Router.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/JN-Router"
chmod 755 "$APP/Contents/MacOS/JN-Router"
cp branding/exports/JN-Router.icns "$APP/Contents/Resources/JN-Router.icns"
if [[ -f branding/exports/logo-1024.png ]]; then
  cp branding/exports/logo-1024.png "$APP/Contents/Resources/Logo.png"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>JN-Router</string>
  <key>CFBundleExecutable</key>
  <string>JN-Router</string>
  <key>CFBundleIconFile</key>
  <string>JN-Router</string>
  <key>CFBundleIdentifier</key>
  <string>net.jnqj.router</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>JN-Router</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD}</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.4</string>
  <key>LSMultipleInstancesProhibited</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>ITSAppUsesNonExemptEncryption</key>
  <false/>
  <key>NSHumanReadableCopyright</key>
  <string>© 金牛论坛® 版权所有。 | © JNQJ.net All Right.</string>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsArbitraryLoads</key>
    <true/>
    <key>NSAllowsLocalNetworking</key>
    <true/>
  </dict>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> ad-hoc 签名并校验"
xattr -cr "$APP"
codesign --force --sign - --identifier net.jnqj.router --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
rm -rf "$DIST/JN-Router.app"
ditto --norsrc --noextattr "$APP" "$DIST/JN-Router.app" 2>/dev/null || true

# ---------------------------------------------------------------------------
# 3. Zip + DMG
# ---------------------------------------------------------------------------
ZIP_NAME="JN-Router-${VERSION}.zip"
DMG_NAME="JN-Router-${VERSION}.dmg"
ZIP="$DIST/$ZIP_NAME"
DMG="$DIST/$DMG_NAME"

echo "==> 生成 ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "==> 生成 DMG"
STAGE="$WORK_DIR/dmg-staging"
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/JN-Router.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/安装说明.txt" <<'TXT'
JN-Router — 安装说明

1. 将 JN-Router.app 拖入右侧的 Applications（应用程序）文件夹。
2. 首次打开时，若 macOS 提示「无法验证开发者」，请在「访达」中右键点击
   JN-Router.app 并选择「打开」，或执行：
   xattr -dr com.apple.quarantine /Applications/JN-Router.app
3. 使用金牛 ID 或邮箱验证码登录后，本地网关才会启动。
4. 之后应用会通过 GitHub Releases 自动检查并安装新版本。

©️ 金牛论坛®️ 版权所有。 | ©️ JNQJ.net All Right.
TXT
hdiutil create -volname "JN-Router ${VERSION}" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

# ---------------------------------------------------------------------------
# 4. Source backup archives + checksums
# ---------------------------------------------------------------------------
echo "==> 生成校验文件与源码备份"
(cd "$DIST" && shasum -a 256 "$ZIP_NAME" > "$ZIP_NAME.sha256")
(cd "$DIST" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256")

SRC_TGZ_NAME="JN-Router-${VERSION}-source.tar.gz"
SRC_ZIP_NAME="JN-Router-${VERSION}-source.zip"
if git rev-parse --verify HEAD >/dev/null 2>&1; then
  git archive --format=tar.gz --prefix="JN-Router-${VERSION}-source/" -o "$DIST/$SRC_TGZ_NAME" HEAD
  git archive --format=zip --prefix="JN-Router-${VERSION}-source/" -o "$DIST/$SRC_ZIP_NAME" HEAD
  (cd "$DIST" && shasum -a 256 "$SRC_TGZ_NAME" > "$SRC_TGZ_NAME.sha256")
  (cd "$DIST" && shasum -a 256 "$SRC_ZIP_NAME" > "$SRC_ZIP_NAME.sha256")
else
  echo "警告：当前没有 Git 提交，跳过源码备份归档" >&2
fi

CHECK_FILES=("$ZIP_NAME" "$DMG_NAME")
[[ -f "$DIST/$SRC_TGZ_NAME" ]] && CHECK_FILES+=("$SRC_TGZ_NAME")
[[ -f "$DIST/$SRC_ZIP_NAME" ]] && CHECK_FILES+=("$SRC_ZIP_NAME")
(cd "$DIST" && shasum -a 256 "${CHECK_FILES[@]}" > checksums.txt)

# ---------------------------------------------------------------------------
# 5. OTA manifest + release body
# ---------------------------------------------------------------------------
NOTES="$ROOT/release-notes/$VERSION.md"
if [[ ! -f "$NOTES" ]]; then
  NOTES="$DIST/default-notes.md"
  printf '## JN-Router %s\n\n- 通过 GitHub Releases 推送的正式版本。\n' "$VERSION" > "$NOTES"
fi
python3 "$ROOT/scripts/make_ota.py" \
  --version "$VERSION" \
  --build "$BUILD" \
  --dist "$DIST" \
  --repo "JenicoLHJ/JN-Router" \
  --notes-file "$NOTES" \
  --output "$DIST/ota.json" \
  --release-body "$DIST/release-body.md"

echo "$VERSION" > "$DIST/version.txt"

echo "==> 打包完成"
ls -lh "$DIST" | sed 's/^/    /'
