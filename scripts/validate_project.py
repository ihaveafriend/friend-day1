#!/usr/bin/env python3
"""Validate Friend Day1 XcodeGen spec and required repository files."""

from __future__ import annotations

import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "ios" / "project.yml"

REQUIRED_TARGETS = {
    "FriendDay1Shared",
    "FriendDay1App",
    "FriendDay1Keyboard",
    "FriendDay1Watch",
}

REQUIRED_FILES = [
    "ios/project.yml",
    "ios/FriendDay1Shared/TaskSorting.swift",
    "ios/FriendDay1Shared/AppGroupStore.swift",
    "ios/FriendDay1Shared/APIClient.swift",
    "ios/FriendDay1Shared/VoiceEngine.swift",
    "ios/FriendDay1App/ContentView.swift",
    "ios/FriendDay1Keyboard/KeyboardViewController.swift",
    "ios/FriendDay1Watch/WatchHomeView.swift",
    "ios/FriendDay1WatchWidget/FriendDay1WatchWidget.swift",
    ".github/workflows/ios-ci.yml",
    ".github/workflows/testflight.yml",
    "backend/app/main.py",
    "backend/app/sorting.py",
    "README.md",
    "CHANGELOG.md",
    "ios/FriendDay1Keyboard/KeyboardRootView.swift",
    "ios/FriendDay1App/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
    "ios/FriendDay1App/Assets.xcassets/AppIcon.appiconset/Contents.json",
    "ios/FriendDay1Watch/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
    "ios/FriendDay1Watch/Assets.xcassets/AppIcon.appiconset/Contents.json",
    "assets/brand/FriendDay1-AppIcon-1024.png",
]


def main() -> int:
    missing = [path for path in REQUIRED_FILES if not (ROOT / path).exists()]
    if missing:
        print("Missing files:")
        for path in missing:
            print(f"  - {path}")
        return 1

    data = yaml.safe_load(PROJECT.read_text(encoding="utf-8"))
    targets = set((data.get("targets") or {}).keys())
    absent = REQUIRED_TARGETS - targets
    if absent:
        print(f"project.yml missing targets: {sorted(absent)}")
        return 1

    app_group = "group.com.friendday1.app"
    entitlements = [
        ROOT / "ios/FriendDay1App/FriendDay1App.entitlements",
        ROOT / "ios/FriendDay1Keyboard/FriendDay1Keyboard.entitlements",
        ROOT / "ios/FriendDay1Watch/FriendDay1Watch.entitlements",
        ROOT / "ios/FriendDay1WatchWidget/FriendDay1WatchWidget.entitlements",
    ]
    for path in entitlements:
        text = path.read_text(encoding="utf-8")
        if app_group not in text:
            print(f"{path} does not declare {app_group}")
            return 1

    watch_ui = (ROOT / "ios/FriendDay1Watch/WatchHomeView.swift").read_text(encoding="utf-8")
    if "正在做" in watch_ui:
        print("Watch UI still contains 正在做")
        return 1

    keyboard = (ROOT / "ios/FriendDay1Keyboard/KeyboardRootView.swift").read_text(encoding="utf-8")
    controller = (ROOT / "ios/FriendDay1Keyboard/KeyboardViewController.swift").read_text(encoding="utf-8")
    if '["Q", "W", "E"' in keyboard or "letterKey" in keyboard:
        print("Keyboard still contains QWERTY letter keys")
        return 1
    if "advanceToNextInputMode" not in controller:
        print("KeyboardViewController must call advanceToNextInputMode")
        return 1
    if "按住说话" not in keyboard:
        print("Keyboard is missing the pure-voice speak control")
        return 1

    changelog = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    if "v0.1" not in changelog or "v0.2" not in changelog or "v0.2.1" not in changelog:
        print("CHANGELOG.md must document v0.1, v0.2 and v0.2.1")
        return 1

    shared = ((data.get("targets") or {}).get("FriendDay1Shared") or {})
    shared_settings = ((shared.get("settings") or {}).get("base") or {})
    if shared.get("entitlements") or shared_settings.get("CODE_SIGN_ENTITLEMENTS"):
        print("FriendDay1Shared must not use provisioning entitlements")
        return 1

    models = (ROOT / "ios/FriendDay1Shared/Models.swift").read_text(encoding="utf-8")
    if "https://day1.richlife.top" not in models:
        print("Default backend URL must be https://day1.richlife.top")
        return 1
    store = (ROOT / "ios/FriendDay1Shared/AppGroupStore.swift").read_text(encoding="utf-8")
    if "?? .pro" not in store:
        print("Default voice tier must be cloud (.pro)")
        return 1
    for plist in (
        "ios/FriendDay1App/Info.plist",
        "ios/FriendDay1Keyboard/Info.plist",
        "ios/FriendDay1Watch/Info.plist",
        "ios/FriendDay1WatchWidget/Info.plist",
    ):
        text = (ROOT / plist).read_text(encoding="utf-8")
        if "FriendDay1APIToken" not in text or "$(FRIEND_DAY1_API_TOKEN)" not in text:
            print(f"{plist} must expose FriendDay1APIToken from the build setting")
            return 1

    export = (ROOT / "ios/ExportOptions.plist").read_text(encoding="utf-8")
    for needle in (
        "35CL48T7Q3",
        "FriendDay1 App Store",
        "FriendDay1 Keyboard App Store",
        "FriendDay1 Watch App Store",
        "FriendDay1 Watch Widget App Store",
        "Apple Distribution",
        "manual",
    ):
        if needle not in export:
            print(f"ExportOptions.plist missing {needle}")
            return 1
    if "app-store-connect" not in export and "app-store" not in export:
        print("ExportOptions.plist must use app-store-connect or app-store")
        return 1

    project_text = PROJECT.read_text(encoding="utf-8")
    if 'FRIEND_DAY1_API_TOKEN: ""' not in project_text:
        print("project.yml must default FRIEND_DAY1_API_TOKEN to an empty string")
        return 1
    if "FriendDay1Shared.entitlements" in project_text:
        print("FriendDay1Shared must not reference entitlements")
        return 1
    if (ROOT / "ios/FriendDay1Shared/FriendDay1Shared.entitlements").exists():
        print("Remove ios/FriendDay1Shared/FriendDay1Shared.entitlements")
        return 1

    workflow = (ROOT / ".github/workflows/testflight.yml").read_text(encoding="utf-8")
    for needle in (
        "FRIEND_DAY1_API_TOKEN",
        "github.run_number",
        "35CL48T7Q3",
        "altool --upload-app",
        "--apiKey",
        "--apiIssuer",
        "AuthKey_",
        "FriendDay1Shared",
    ):
        if needle not in workflow:
            print(f"testflight.yml missing {needle}")
            return 1

    for target_name in ("FriendDay1App", "FriendDay1Watch"):
        settings = ((data.get("targets") or {}).get(target_name) or {}).get("settings") or {}
        base = settings.get("base") or {}
        if base.get("ASSETCATALOG_COMPILER_APPICON_NAME") != "AppIcon":
            print(f"{target_name} is missing ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon")
            return 1

    try:
        from PIL import Image
    except ImportError:
        Image = None

    icon_paths = [
        ROOT / "ios/FriendDay1App/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
        ROOT / "ios/FriendDay1Watch/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
        ROOT / "assets/brand/FriendDay1-AppIcon-1024.png",
    ]
    for path in icon_paths:
        if Image is None:
            break
        with Image.open(path) as image:
            if image.size != (1024, 1024):
                print(f"{path} must be 1024x1024, got {image.size}")
                return 1

    print("project.yml targets:", ", ".join(sorted(targets)))
    print("App Group:", app_group)
    print("App Icon: 1024x1024 AppIcon")
    print("Validation passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
