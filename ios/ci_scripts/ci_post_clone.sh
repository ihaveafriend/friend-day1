#!/bin/sh
set -euo pipefail

# Xcode Cloud: generate the Xcode project from XcodeGen after clone.
brew install xcodegen
cd "$(dirname "$0")/.."
xcodegen generate
