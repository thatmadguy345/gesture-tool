#!/bin/zsh
set -euo pipefail

app_name="Trackpad Gestures.app"
build_dir="dist"
app_dir="$build_dir/$app_name"
install_dir="${HOME}/Applications"
installed_app="$install_dir/$app_name"
signing_identity="${CODESIGN_IDENTITY:--}"

pkill -x trackpad_gesture 2>/dev/null || true
rm -rf "$app_dir"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"

swiftc main.swift \
  -o "$app_dir/Contents/MacOS/trackpad_gesture" \
  -framework AppKit \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework ApplicationServices

cp Info.plist "$app_dir/Contents/Info.plist"
if [[ "$signing_identity" == "-" ]]; then
  echo "Warning: using ad-hoc signing; macOS may ask for Accessibility permission after rebuilds."
else
  echo "Signing with: $signing_identity"
fi
codesign --force --deep --sign "$signing_identity" "$app_dir"
mkdir -p "$install_dir"
rm -rf "$installed_app"
cp -R "$app_dir" "$installed_app"
echo "Built app: $(pwd)/$app_dir"
echo "Installed app: $installed_app"

# Development mode: force macOS to show its real consent flow again for
# this bundle after every rebuild. This is intentionally not suitable for
# a production installer.
tccutil reset Accessibility local.trackpad-gestures 2>/dev/null || true
tccutil reset ListenEvent local.trackpad-gestures 2>/dev/null || true

open "$installed_app"
