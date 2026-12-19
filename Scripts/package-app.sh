#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
VERSION="${INSTANTEX_VERSION:-0.4.0}"
BUILD_NUMBER="${INSTANTEX_BUILD_NUMBER:-4}"
OUTPUT="${INSTANTEX_OUTPUT_DIR:-$ROOT/dist}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
  echo "Expected a numeric InstanTeX version and build number." >&2
  exit 2
fi
if [[ -n "${INSTANTEX_PREBUILT_BINARY:-}" ]]; then
  BIN="$INSTANTEX_PREBUILT_BINARY"
else
  echo "==> Building InstanTeX ($CONFIG)"
  swift build -c "$CONFIG"
  BIN="$(swift build -c "$CONFIG" --show-bin-path)/InstanTeX"
fi
test -x "$BIN"
mkdir -p "$OUTPUT"
OUTPUT="$(cd "$OUTPUT" && pwd)"
APP="$OUTPUT/InstanTeX.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
FRAMEWORKS="$CONTENTS/Frameworks"
RES="$CONTENTS/Resources"

rm -rf "$APP"
mkdir -p "$MACOS" "$FRAMEWORKS" "$RES"

BIN_DIR="$(dirname "$BIN")"
cp "$BIN" "$MACOS/InstanTeX"
chmod +x "$MACOS/InstanTeX"

# SPM resource bundle (required if code ever uses Bundle.module)
BUNDLE_SRC="$BIN_DIR/InstanTeX_InstanTeX.bundle"
if [[ -d "$BUNDLE_SRC" ]]; then
  cp -R "$BUNDLE_SRC" "$RES/"
  cp -R "$BUNDLE_SRC" "$MACOS/"
fi

# Bundle TeXpresso + engine if built
TEXPRESSO_BUNDLED=0
if [[ -x "$ROOT/Vendor/texpresso/build/texpresso" && -x "$ROOT/Vendor/texpresso/build/texpresso-xetex" ]]; then
  TEXPRESSO_SOURCE="$ROOT/Vendor/texpresso/build"
  cp "$ROOT/Vendor/texpresso/build/texpresso" "$MACOS/texpresso"
  cp "$ROOT/Vendor/texpresso/build/texpresso-xetex" "$MACOS/texpresso-xetex"
  chmod +x "$MACOS/texpresso" "$MACOS/texpresso-xetex"
  TEXPRESSO_BUNDLED=1
elif [[ -x "$ROOT/.build/texpresso/texpresso" && -x "$ROOT/.build/texpresso/texpresso-xetex" ]]; then
  TEXPRESSO_SOURCE="$ROOT/.build/texpresso"
  cp "$ROOT/.build/texpresso/texpresso" "$MACOS/texpresso"
  cp "$ROOT/.build/texpresso/texpresso-xetex" "$MACOS/texpresso-xetex"
  chmod +x "$MACOS/texpresso" "$MACOS/texpresso-xetex"
  TEXPRESSO_BUNDLED=1
else
  echo "warning: TeXpresso binaries not found; run Scripts/build-texpresso.sh" >&2
fi

BUNDLED_EXECS=("$MACOS/InstanTeX")
if [[ "$TEXPRESSO_BUNDLED" -eq 1 ]]; then
  BUNDLED_EXECS+=("$MACOS/texpresso" "$MACOS/texpresso-xetex")
  if [[ -f "$TEXPRESSO_SOURCE/texpresso.preview" ]]; then
    cp "$TEXPRESSO_SOURCE/texpresso.preview" "$MACOS/"
  fi
fi

# Bundle Tectonic if available so the .app works out-of-the-box without MacTeX
TECTONIC_BIN="$(command -v tectonic || true)"
if [[ -z "$TECTONIC_BIN" && -x "/opt/homebrew/bin/tectonic" ]]; then
  TECTONIC_BIN="/opt/homebrew/bin/tectonic"
elif [[ -z "$TECTONIC_BIN" && -x "/usr/local/bin/tectonic" ]]; then
  TECTONIC_BIN="/usr/local/bin/tectonic"
fi
if [[ -n "$TECTONIC_BIN" && -x "$TECTONIC_BIN" ]]; then
  echo "==> Bundling Tectonic engine ($TECTONIC_BIN)"
  cp "$TECTONIC_BIN" "$MACOS/tectonic"
  chmod +x "$MACOS/tectonic"
  BUNDLED_EXECS+=("$MACOS/tectonic")
fi

echo "==> Bundling dynamic libraries for standalone distribution"
python3 "$ROOT/Scripts/bundle-dylibs.py" "$FRAMEWORKS" "${BUNDLED_EXECS[@]}"

cp "$ROOT/Resources/AppIcon.icns" "$RES/AppIcon.icns"

# Sample + Info.plist
cp -R "$ROOT/Samples" "$RES/" 2>/dev/null || true
cp "$ROOT/Sources/InstanTeX/Resources/sample.tex" "$RES/sample.tex" 2>/dev/null || true
cp "$ROOT/Vendor/SyncTeX/LICENSE" "$RES/SyncTeX-LICENSE"
cp "$ROOT/LICENSE" "$RES/InstanTeX-LICENSE"
cp "$ROOT/THIRD-PARTY-NOTICES.md" "$RES/"
if [[ "$TEXPRESSO_BUNDLED" -eq 1 && -f "$ROOT/Vendor/texpresso/LICENSE" ]]; then
  cp "$ROOT/Vendor/texpresso/LICENSE" "$RES/TeXpresso-LICENSE"
fi
if command -v brew >/dev/null 2>&1; then
  MUPDF_PREFIX="$(brew --prefix mupdf 2>/dev/null || true)"
  if [[ -n "$MUPDF_PREFIX" && -f "$MUPDF_PREFIX/COPYING" ]]; then
    cp "$MUPDF_PREFIX/COPYING" "$RES/MuPDF-LICENSE"
  fi
  TECTONIC_PREFIX="$(brew --prefix tectonic 2>/dev/null || true)"
  if [[ -x "$MACOS/tectonic" && -n "$TECTONIC_PREFIX" && -f "$TECTONIC_PREFIX/LICENSE" ]]; then
    cp "$TECTONIC_PREFIX/LICENSE" "$RES/Tectonic-LICENSE"
  fi
fi

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>InstanTeX</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.instantex.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>InstanTeX</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key>
      <string>LaTeX Document</string>
      <key>CFBundleTypeRole</key>
      <string>Editor</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>public.tex</string>
        <string>public.plain-text</string>
      </array>
      <key>CFBundleTypeExtensions</key>
      <array>
        <string>tex</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# Sign bundled Frameworks and executables cleanly (set CODESIGN_IDENTITY for Developer ID)
SIGN_ID="${CODESIGN_IDENTITY:--}"
if command -v codesign >/dev/null 2>&1; then
  echo "==> Signing app bundle ($SIGN_ID)"
  for dylib in "$FRAMEWORKS"/*.dylib; do
    [[ -e "$dylib" ]] && codesign --force --sign "$SIGN_ID" "$dylib"
  done
  [[ -x "$MACOS/texpresso" ]] && codesign --force --sign "$SIGN_ID" "$MACOS/texpresso"
  [[ -x "$MACOS/texpresso-xetex" ]] && codesign --force --sign "$SIGN_ID" "$MACOS/texpresso-xetex"
  [[ -x "$MACOS/tectonic" ]] && codesign --force --sign "$SIGN_ID" "$MACOS/tectonic"
  codesign --force --deep --sign "$SIGN_ID" "$APP"
fi

# Distributable archives
ZIP="$OUTPUT/InstanTeX-macOS.zip"
DMG="$OUTPUT/InstanTeX.dmg"
rm -f "$ZIP" "$DMG"
ditto -c -k --keepParent "$APP" "$ZIP"

if [[ "${INSTANTEX_BUILD_DMG:-1}" == 1 ]] && command -v hdiutil >/dev/null 2>&1; then
  mkdir -p "$ROOT/.build"
  DMG_STAGE="$(mktemp -d "$ROOT/.build/instantex-dmg.XXXXXX")"
  trap 'rm -rf "$DMG_STAGE"' EXIT
  cp -R "$APP" "$DMG_STAGE/"
  ln -s /Applications "$DMG_STAGE/Applications"
  hdiutil create -volname "InstanTeX" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$DMG_STAGE"
  trap - EXIT
fi

echo "==> App ready: $APP"
echo "    Zip: $ZIP"
[[ -f "$DMG" ]] && echo "    DMG: $DMG"
echo "    open \"$APP\""
