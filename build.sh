#!/bin/zsh
# Builds Nxtch.app next to this script.
# Usage: ./build.sh [--run] [--install] [--uninstall]
#   --install    copies it to /Applications and runs it from there
#   --uninstall  removes the app, its settings, its data and its permissions (builds nothing)
#
# Signs with your "Apple Development" certificate when one is valid, so macOS keeps the audio and
# Accessibility grants across rebuilds. Without one it signs ad hoc, and macOS may ask again after
# every build. Set SIGN_ID to pick a specific identity.
set -euo pipefail
cd "$(dirname "$0")"
if [[ $EUID -eq 0 ]]; then echo "Run build.sh as yourself, not with sudo." >&2; exit 1; fi
APP=Nxtch.app
BUNDLE_ID=dev.nxtch.app

# A real nxtch: named Nxtch.app, not a symlink, with nxtch's bundle id. Nothing else gets run or rm -rf'd.
is_nxtch() {
  [[ "${1:t}" == "$APP" && ! -L "$1" &&
     "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null)" == "$BUNDLE_ID" ]]
}

if [[ " $* " == *" --uninstall "* ]]; then
  INSTALLED="/Applications/$APP"
  if [[ -e "$INSTALLED" || -L "$INSTALLED" ]] && ! is_nxtch "$INSTALLED"; then
    echo "$INSTALLED doesnt look like nxtch. Not touching it." >&2; exit 1
  fi
  LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  # Launch at login is registered against the installed app, so turn it off before removing it.
  [[ -x "$INSTALLED/Contents/MacOS/Nxtch" ]] && "$INSTALLED/Contents/MacOS/Nxtch" --unregister-login-item || true
  # Permissions are looked up through the installed app, so reset them while it still exists.
  if tccutil reset All "$BUNDLE_ID" >/dev/null 2>&1; then PERMS="reset"; else PERMS="NOT reset (remove nxtch by hand in System Settings > Privacy & Security)"; fi
  # Wait for nxtch to be gone: it would write its settings back on the way out.
  pkill -x Nxtch 2>/dev/null || true
  for _ in {1..50}; do pgrep -x Nxtch >/dev/null || break; sleep 0.1; done
  "$LSREGISTER" -u "$INSTALLED" "$PWD/$APP" >/dev/null 2>&1 || true
  rm -rf "$INSTALLED" "$APP"
  rm -rf "$HOME/Library/Application Support/nxtch"
  # Settings, and everything macOS keeps per app. dev.notchmixer.app is the id nxtch had under its first name.
  for ID in "$BUNDLE_ID" dev.notchmixer.app; do
    defaults delete "$ID" 2>/dev/null || true
    rm -rf "$HOME/Library/Preferences/$ID.plist" "$HOME/Library/Caches/$ID" "$HOME/Library/HTTPStorages/$ID" \
           "$HOME/Library/Saved Application State/$ID.savedState" \
           "$(getconf DARWIN_USER_CACHE_DIR)$ID" "$(getconf DARWIN_USER_TEMP_DIR)$ID"
  done
  echo "Uninstalled nxtch: app, settings, caches, shelf and clipboard history removed. Permissions: $PERMS."
  exit 0
fi

# swiftc directly, not swift build: the free command line tools can compile nxtch this way, while
# their swiftpm fails on recent macOS. So full Xcode is not needed. (swift test still uses swiftpm.)
# SwiftUI's macros (@State, @FocusState, @Observable, #Preview) need a plugin that ships with Xcode,
# not with the command line tools, so they build here and break for anyone without Xcode. 0.6.6
# shipped @State and a friend's build failed: this stops it before it compiles.
if grep -nE '@(State|FocusState|Observable|Entry|Previewable)\b|#Preview' Sources/Nxtch/*.swift | grep -v '^[^:]*:[0-9]*: *//'; then
  echo "build.sh: the lines above use a SwiftUI macro, which only builds with full Xcode. Use a property wrapper (@StateObject, @ObservedObject) or plain state instead." >&2
  exit 1
fi
# nxtch goes online in exactly one place: the Check for Updates button, in Updates.swift, once
# per press and never on its own. No other file may use a networking API, so "it never goes
# online unless you press that button" stays something you can check by reading one file.
if grep -nE 'URLSession|URLRequest|NSURLConnection|NSURLDownload|NWConnection|NWListener|CFHTTP|CFStream|CFSocket|import Network|import WebKit|WKWebView|contentsOf: *URL\(string|String\(contentsOf: *URL\(string' Sources/Nxtch/*.swift | grep -v '^Sources/Nxtch/Updates.swift:'; then
  echo "build.sh: the lines above use a networking API outside Updates.swift. nxtch only goes online when Check for Updates is pressed." >&2
  exit 1
fi
if grep -nE 'NSURL|CFURL.*http|socket\(|connect\(|getaddrinfo|CFNetwork|nw_' Helper/NowPlayingHelper.m | grep -v 'fileURLWithPath'; then
  echo "build.sh: the helper must not go online." >&2
  exit 1
fi
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" .build
# Apple silicon only: every Mac with a notch has one.
xcrun swiftc -O -wmo -module-name Nxtch -target arm64-apple-macosx14.2 \
  -module-cache-path .build/module-cache Sources/Nxtch/*.swift -o "$APP/Contents/MacOS/Nxtch"
# Local symbol names are only for debuggers: about half the binary, none of it loaded at run time.
strip -x "$APP/Contents/MacOS/Nxtch"
# The now-playing helper: a small library that /usr/bin/perl loads, since macOS only lets Apple's
# own programs read what's playing (see Helper/NowPlayingHelper.m). Signed before the app is.
mkdir -p "$APP/Contents/Frameworks"
xcrun clang -arch arm64 -mmacosx-version-min=14.2 -dynamiclib -fobjc-arc -O2 -Wall \
  -framework Foundation Helper/NowPlayingHelper.m -o "$APP/Contents/Frameworks/NowPlayingHelper.dylib"
strip -x "$APP/Contents/Frameworks/NowPlayingHelper.dylib"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

SIGN_ID=${SIGN_ID:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')}
# Hardened runtime blocks DYLD_INSERT_LIBRARIES injection into nxtch and its permissions.
codesign --force --sign "${SIGN_ID:--}" "$APP/Contents/Frameworks/NowPlayingHelper.dylib"
codesign --force --options runtime --sign "${SIGN_ID:--}" "$APP"
echo "Built $(pwd)/$APP (signed: ${SIGN_ID:-ad hoc})"

if [[ " $* " == *" --install "* ]]; then
  if [[ -e "/Applications/$APP" || -L "/Applications/$APP" ]] && ! is_nxtch "/Applications/$APP"; then
    echo "/Applications/$APP doesnt look like nxtch. Not touching it." >&2; exit 1
  fi
  pkill -x Nxtch 2>/dev/null && sleep 1 || true
  rm -rf "/Applications/$APP" && cp -R "$APP" /Applications/
  echo "Installed /Applications/$APP"
  open "/Applications/$APP"
elif [[ " $* " == *" --run "* ]]; then
  pkill -x Nxtch 2>/dev/null && sleep 1 || true
  open "$APP"
fi
