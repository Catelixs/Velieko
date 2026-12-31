#!/bin/zsh
# Builds a standalone Velieko.app bundle using swift build (no Xcode required).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Prefer a universal binary (Apple Silicon + Intel) so the same .app runs on
# every Mac. If the installed toolchain cannot cross-compile, fall back to the
# host architecture.
UNIVERSAL_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path 2>/dev/null || true)"
BINARY=""
if [ -n "$UNIVERSAL_DIR" ] && swift build -c release --arch arm64 --arch x86_64; then
  if [ -f "$UNIVERSAL_DIR/Velieko" ]; then
    BINARY="$UNIVERSAL_DIR/Velieko"
  fi
fi
if [ -z "$BINARY" ]; then
  echo "Universal build unavailable; building for this Mac's architecture only." >&2
  swift build -c release
  BINARY="$ROOT/.build/release/Velieko"
fi
echo "Architectures: $(lipo -archs "$BINARY" 2>/dev/null || echo unknown)"

# Ensure the custom icon exists.
if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
  "$ROOT/Scripts/make-icon.sh" >/dev/null
fi

# Put the app together outside the project: macOS adds file attributes to apps in
# Documents, which makes signing fail. The current app stays until this succeeds.
FINAL="$ROOT/Velieko.app"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/Velieko.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BINARY" "$APP/Contents/MacOS/Velieko"
# The debug information contains the folders of the Mac it was built on.
strip -S -x "$APP/Contents/MacOS/Velieko"

# Install app icon if available.
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  mkdir -p "$APP/Contents/Resources"
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# Bundle the illustrations and photos used by the image templates.
if [ -d "$ROOT/Resources/FreeImages" ]; then
  mkdir -p "$APP/Contents/Resources/FreeImages"
  cp "$ROOT"/Resources/FreeImages/*.jpg "$APP/Contents/Resources/FreeImages/" 2>/dev/null || true
fi

# Bundle the looping videos of the templates.
mkdir -p "$APP/Contents/Resources/LiveVideos"
cp "$ROOT"/Resources/LiveVideos/*.mp4 "$APP/Contents/Resources/LiveVideos/"

# Bundle the model that cuts hair and fur out of a photo.
mkdir -p "$APP/Contents/Resources/Models"
cp -R "$ROOT"/Resources/Models/* "$APP/Contents/Resources/Models/"

cat > "$APP/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>Velieko</string>
  <key>CFBundleDisplayName</key>
  <string>Velieko</string>
  <key>CFBundleIdentifier</key>
  <string>io.github.catelixs.velieko</string>
  <key>CFBundleExecutable</key>
  <string>Velieko</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIconName</key>
  <string>AppIcon</string>
  <key>CFBundleShortVersionString</key>
  <string>1.8.0</string>
  <key>CFBundleVersion</key>
  <string>33</string>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
    <string>en</string>
    <string>nl</string>
  </array>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <!-- macOS otherwise keeps over 100 MB of empty memory for Velieko after looking for what is in front of a video. -->
  <key>LSEnvironment</key>
  <dict>
    <key>MallocLargeCache</key>
    <string>0</string>
  </dict>
  <key>LSUIElement</key>
  <true/>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>io.github.catelixs.velieko.share</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>velieko</string>
        <string>livewallpaper</string>
      </array>
    </dict>
  </array>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>io.github.catelixs.velieko.lwp</string>
      <key>UTTypeDescription</key>
      <string>Velieko-pakket</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>public.data</string>
        <string>public.zip-archive</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>lwp</string>
        </array>
      </dict>
    </dict>
  </array>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key>
      <string>Velieko-pakket</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>LSHandlerRank</key>
      <string>Owner</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>io.github.catelixs.velieko.lwp</string>
      </array>
      <key>CFBundleTypeExtensions</key>
      <array>
        <string>lwp</string>
      </array>
    </dict>
  </array>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsArbitraryLoads</key>
    <true/>
  </dict>
</dict>
</plist>
PLIST

# Sign the bundle so macOS accepts it when double-clicked and the
# icon/Info.plist are properly bound to the signature. The family signs with the one
# "Catelixs Self-Signed" certificate on this Mac, so macOS keeps its permissions over updates;
# without it (someone else building it) the app is signed ad hoc.
xattr -cr "$APP"
# With an Apple Developer account: SIGN_IDENTITY="Developer ID Application: …"
if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
  OWN="$(security find-identity -p codesigning 2>/dev/null | awk '/"Catelixs Self-Signed"/ { print $2; exit }' || true)"
  if [ -z "$OWN" ]; then echo "Note: no \"Catelixs Self-Signed\" certificate, so ad hoc signed." >&2; fi
  # Hardened runtime: no other program can slip its own code into the app (DYLD_INSERT_LIBRARIES).
  codesign --force --deep --options runtime --sign "${OWN:--}" "$APP"
fi
codesign --verify --deep --strict "$APP"
if grep -rqaF "$HOME" "$APP"; then
  echo "Stopped: the app contains the path of your home folder." >&2
  exit 1
fi
rm -rf "$FINAL"
ditto "$APP" "$FINAL"
xattr -dr com.apple.quarantine "$FINAL" 2>/dev/null || true

echo "Built $FINAL"
