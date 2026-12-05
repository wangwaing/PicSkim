#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
output_dir="$root/开发版"
if [[ "${root##*/}" == 应用 && -f "$root/../项目记录.md" ]]; then
  output_dir="$root/../开发版"
fi
if [[ $# -gt 1 || (${1:-} != --compact && $# -ne 0) ]]; then
  echo '用法：package-mac.sh [--compact]' >&2
  exit 2
fi
read -r version < "$root/VERSION"
output="$output_dir/影见-PicSkim-${version}-精简版.dmg"
if [[ -e "$output" ]]; then echo '输出已存在。'; exit 1; fi
export LIGHTVIEW_BUILD_DIR="${LIGHTVIEW_BUILD_DIR:-$root/build-compact}"
"$root/scripts/build-mac.sh"
work="$(mktemp -d /private/tmp/picskim-package.XXXXXX)"
trap 'rm -rf -- "$work"' EXIT
stage="$work/volume"
mkdir "$stage"
bundle="$stage/PicSkim.app"
ditto "$LIGHTVIEW_BUILD_DIR/PicSkim.app" "$bundle"
[[ "$(plutil -extract CFBundleShortVersionString raw "$bundle/Contents/Info.plist")" == "$version" ]]
python3 "$root/scripts/verify-bundle.py" "$bundle" --no-qt
codesign --force --deep --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
mkdir "$stage/许可证"
cp "$root/许可证/Sparkle-LICENSE.txt" "$stage/许可证/"
cp "$root/README.md" "$stage/使用说明.md"
cp "$root/CHANGELOG.md" "$stage/更新日志.md"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "影见 PicSkim ${version} 精简版" -srcfolder "$stage" -format ULMO "$work/PicSkim.dmg"
hdiutil verify "$work/PicSkim.dmg"
mkdir -p "$output_dir"
cp -n "$work/PicSkim.dmg" "$output"
hdiutil verify "$output"
echo "已生成：$output"
