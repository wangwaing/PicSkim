#!/bin/bash
set -euo pipefail
if [[ $# -ne 1 ]]; then
  echo 'Usage: compile-mac-icon.sh OUTPUT_DIRECTORY' >&2
  exit 2
fi
source_root="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$1"
output="$(cd "$1" && pwd)"
xcrun --sdk macosx actool "$source_root/macos/PicSkim.icon" \
  --compile "$output" --platform macosx --target-device mac \
  --minimum-deployment-target 27.2 --app-icon PicSkim \
  --optimization space --output-partial-info-plist "$output/icon-info.plist" --notices --warnings
test -s "$output/Assets.car"
