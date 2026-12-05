#!/usr/bin/env bash
# Regenerates every raster icon from the SVG sources in assets/brand.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

render() { # render <svg> <size> <png>
  if command -v inkscape >/dev/null; then
    inkscape "$1" -w "$2" -h "$2" -o "$3" >/dev/null 2>&1
  elif command -v rsvg-convert >/dev/null; then
    rsvg-convert -w "$2" -h "$2" -o "$3" "$1"
  else
    echo "Inkscape or rsvg-convert is required." >&2
    exit 1
  fi
}

brand=assets/brand
render "$brand/arche-icon-square.svg" 1024 "$brand/app-icon.png"
magick "$brand/app-icon.png" -alpha off -type TrueColor -strip "$brand/app-icon.png"
cp "$brand/app-icon.png" docs/app-icon.png
cp "$brand/arche-icon.svg" docs/favicon.svg

for entry in mdpi:48:108 hdpi:72:162 xhdpi:96:216 xxhdpi:144:324 xxxhdpi:192:432; do
  IFS=: read -r density legacy adaptive <<<"$entry"
  directory="android/app/src/main/res/mipmap-$density"
  render "$brand/arche-icon.svg" "$legacy" "$directory/ic_launcher.png"
  render "$brand/arche-foreground.svg" "$adaptive" "$directory/ic_launcher_foreground.png"
  render "$brand/arche-monochrome.svg" "$adaptive" "$directory/ic_launcher_monochrome.png"
done

for output in ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-*.png; do
  name=${output##*/}
  if [[ $name =~ ^Icon-App-([0-9.]+)x[0-9.]+@([0-9])x\.png$ ]]; then
    pixels=$(awk -v size="${BASH_REMATCH[1]}" -v scale="${BASH_REMATCH[2]}" \
      'BEGIN { printf "%.0f", size * scale }')
    magick "$brand/app-icon.png" -filter Lanczos -resize "${pixels}x${pixels}" \
      -alpha off -type TrueColor -strip "$output"
  fi
done

echo "Android, iOS and site icons generated."
