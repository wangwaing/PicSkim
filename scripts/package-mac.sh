#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
output_dir="$root/开发版"
if [[ "${root##*/}" == 应用 && -f "$root/../项目记录.md" ]]; then
  output_dir="$root/../开发版"
fi
read -r version < "$root/VERSION"
output="$output_dir/影见-PicSkim-${version}.dmg"
volume="影见 PicSkim ${version}"
format=UDZO
if [[ "${1:-}" == --compact && $# -eq 1 ]]; then
  : "${QT_PREFIX:?请将 QT_PREFIX 指向包含 Qt Base、Qt SVG 和 Qt Image Formats 的官方 Qt SDK。}"
  output="$output_dir/影见-PicSkim-${version}-精简版.dmg"
  volume="影见 PicSkim ${version} 精简版"
  format=ULMO
  export LIGHTVIEW_BUILD_DIR="${LIGHTVIEW_BUILD_DIR:-$root/build-compact}"
elif [[ $# -ne 0 ]]; then
  echo '用法：package-mac.sh [--compact]' >&2
  exit 2
fi
if [[ -e "$output" ]]; then echo '输出已存在，请选择新版本名后再打包，避免覆盖已有开发版。'; exit 1; fi
"$root/scripts/build-mac.sh"
work="$(mktemp -d /private/tmp/picskim-package.XXXXXX)"
trap 'rm -rf -- "$work"' EXIT
stage="$work/volume"
mkdir "$stage"
bundle="$stage/PicSkim.app"
ditto "${LIGHTVIEW_BUILD_DIR:-$root/build}/PicSkim.app" "$bundle"
[[ "$(plutil -extract CFBundleShortVersionString raw "$bundle/Contents/Info.plist")" == "$version" ]]
qt_prefix="${QT_PREFIX:-$(brew --prefix qtbase)}"
if [[ "$format" == ULMO ]]; then
  "$qt_prefix/bin/macdeployqt" "$bundle"
else
  svg_lib="$(brew --prefix qtsvg)/lib"
  mkdir -p "$bundle/Contents/Frameworks"
  ditto "$svg_lib/QtSvg.framework" "$bundle/Contents/Frameworks/QtSvg.framework"
  chmod -R u+w "$bundle/Contents/Frameworks/QtSvg.framework"
  "$qt_prefix/bin/macdeployqt" "$bundle" -always-overwrite -no-strip -libpath="$svg_lib"
fi
# Keep every bundled Mach-O arm64-only; packaging fails if a component lacks it.
while IFS= read -r -d '' file_path; do
  if file -b "$file_path" | /usr/bin/grep -q 'Mach-O'; then
    arches="$(lipo -archs "$file_path")"
    if [[ "$arches" != arm64 ]]; then
      lipo "$file_path" -thin arm64 -output "$file_path.arm64"
      mv "$file_path.arm64" "$file_path"
    fi
  fi
done < <(find "$bundle" -type f -print0)
if [[ "$format" == UDZO ]]; then
  python3 "$root/scripts/fix-bundle-paths.py" "$bundle"
fi
python3 "$root/scripts/verify-bundle.py" "$bundle"
codesign --force --deep --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
if [[ "$format" == ULMO ]]; then
  mkdir "$stage/许可证"
  ditto "$root/许可证/Qt-LGPL-3.0.txt" "$stage/许可证/Qt-LGPL-3.0.txt"
  ditto "$root/许可证/Qt-GPL-3.0.txt" "$stage/许可证/Qt-GPL-3.0.txt"
  ditto "$root/许可证/Sparkle-LICENSE.txt" "$stage/许可证/Sparkle-LICENSE.txt"
  ditto "$root/许可证/精简版说明.md" "$stage/许可证/精简版说明.md"
else
  ditto "$root/许可证" "$stage/许可证"
fi
cp "$root/README.md" "$stage/使用说明.md"
cp "$root/CHANGELOG.md" "$stage/更新日志.md"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "$volume" -srcfolder "$stage" -format "$format" "$work/PicSkim.dmg"
hdiutil verify "$work/PicSkim.dmg"
mkdir -p "$(dirname "$output")"
cp -n "$work/PicSkim.dmg" "$output"
hdiutil verify "$output"
echo "已生成：$output"
