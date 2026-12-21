#!/bin/bash
# Mandatory App Group gate (runs in CI via XcodeGen postBuildScripts / scheme archive post-action).
# Usage: verify_app_group.sh sources            -> check .entitlements source files
#        verify_app_group.sh archive <path.xcarchive>
#        verify_app_group.sh app <path/FriendDay1.app>
set -uo pipefail
GROUP="group.com.friendday1.app"
IOS_DIR="$(cd "$(dirname "$0")/../ios" && pwd)"
fail=0

check_sources() {
  for f in FriendDay1App/FriendDay1App.entitlements \
           FriendDay1Keyboard/FriendDay1Keyboard.entitlements \
           FriendDay1Watch/FriendDay1Watch.entitlements \
           FriendDay1WatchWidget/FriendDay1WatchWidget.entitlements; do
    echo "== entitlements file: $f =="
    cat "$IOS_DIR/$f"
    if /usr/libexec/PlistBuddy -c 'Print :com.apple.security.application-groups' "$IOS_DIR/$f" 2>/dev/null | grep -q "$GROUP"; then
      echo "OK: $f has $GROUP"
    else
      echo "error: $f is missing $GROUP (XcodeGen may have wiped it)"; fail=1
    fi
  done
}

check_bundle() {
  local bundle="$1"
  echo "== codesign -d --entitlements : $(basename "$bundle") =="
  codesign -d --entitlements :- --xml "$bundle" 2>/dev/null || codesign -d --entitlements :- "$bundle" 2>/dev/null || true
  echo
  local out
  out="$( (codesign -d --entitlements :- --xml "$bundle" 2>/dev/null || codesign -d --entitlements :- "$bundle") 2>/dev/null | tr '\0' ' ')"
  echo "-- embedded.mobileprovision application-groups --"
  security cms -D -i "$bundle/embedded.mobileprovision" 2>/dev/null \
    | /usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.security.application-groups' 2>/dev/null || echo "(none)"
  if printf '%s' "$out" | grep -q "$GROUP"; then
    echo "OK: signed $(basename "$bundle") contains $GROUP"
  else
    echo "error: signed $(basename "$bundle") does NOT contain $GROUP"; fail=1
  fi
}

check_app() {
  local app="$1"
  [ -d "$app" ] || { echo "error: app bundle not found: $app"; exit 1; }
  check_bundle "$app"
  check_bundle "$app/PlugIns/FriendDay1Keyboard.appex"
  local w="$app/Watch/FriendDay1Watch.app"
  if [ -d "$w" ]; then
    check_bundle "$w"
    [ -d "$w/PlugIns/FriendDay1WatchWidget.appex" ] && check_bundle "$w/PlugIns/FriendDay1WatchWidget.appex"
  fi
}

case "${1:-}" in
  sources) check_sources ;;
  app) check_app "${2:?app path}" ;;
  archive)
    A="${2:?archive path}"
    echo "App Group gate for archive: $A"
    check_app "$A/Products/Applications/FriendDay1.app" ;;
  *) echo "usage: $0 sources|app <app>|archive <xcarchive>"; exit 2 ;;
esac

if [ "$fail" -ne 0 ]; then
  echo "error: App Group verification FAILED"
  exit 1
fi
echo "App Group verification passed"
