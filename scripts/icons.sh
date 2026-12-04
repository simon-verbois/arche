#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
command -v magick >/dev/null || {
  echo "ImageMagick 7 (magick) est requis." >&2
  exit 1
}

source=assets/brand/folira-original.png

# Preserve the original drawing exactly. Closing the small opening at the bottom
# keeps the exterior flood fill out of the folder; its original pixels are then restored.
magick "$source" -alpha on \
  -stroke '#399c7d' -strokewidth 6 -draw 'line 568,676 618,676' -stroke none \
  -fuzz 12% -fill none -draw 'alpha 0,0 floodfill' \
  \( "$source" -alpha on -crop 56x56+565+625 +repage \) \
  -geometry +565+625 -compose over -composite \
  -draw 'alpha 480,860 floodfill' -draw 'alpha 826,880 floodfill' \
  -strip assets/brand/folira.png

magick assets/brand/folira.png -crop 446x361+409+332 +repage \
  -strip assets/brand/folira-mark.png

# Increase launcher contrast without changing the original drawing or its white details.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
magick assets/brand/folira-mark.png -alpha off \
  -fx '((g-r)>0.055 && (g-b)>0.01 && g<0.92) ? 1 : 0' "$work/mask.png"
magick assets/brand/folira-mark.png -modulate 60,125,100 "$work/dark.png"
magick "$work/dark.png" "$work/mask.png" -alpha off \
  -compose CopyOpacity -composite "$work/dark-masked.png"
magick assets/brand/folira-mark.png "$work/dark-masked.png" \
  -compose over -composite "$work/contrast.png"
magick "$work/contrast.png" -resize '92%x100%' "$work/narrow.png"
magick "$work/narrow.png" -trim +repage "$work/centered.png"

magick -size 1024x1024 xc:'#e3ede7' \
  \( "$work/centered.png" -resize 545x545 \) \
  -gravity center -compose over -composite \
  -alpha off -type TrueColor -strip assets/brand/app-icon.png

foreground="$work/foreground.png"
magick -background none "$work/centered.png" \
  -resize 545x545 -gravity center -extent 1024x1024 "$foreground"

for entry in mdpi:48:108 hdpi:72:162 xhdpi:96:216 xxhdpi:144:324 xxxhdpi:192:432; do
  IFS=: read -r density legacy adaptive <<<"$entry"
  directory="android/app/src/main/res/mipmap-$density"
  magick assets/brand/app-icon.png -filter Lanczos -resize "${legacy}x${legacy}" \
    -strip "$directory/ic_launcher.png"
  magick "$foreground" -filter Lanczos -resize "${adaptive}x${adaptive}" \
    -strip "$directory/ic_launcher_foreground.png"
done

for output in ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-*.png; do
  name=${output##*/}
  if [[ $name =~ ^Icon-App-([0-9.]+)x[0-9.]+@([0-9])x\.png$ ]]; then
    pixels=$(awk -v size="${BASH_REMATCH[1]}" -v scale="${BASH_REMATCH[2]}" \
      'BEGIN { printf "%.0f", size * scale }')
    magick assets/brand/app-icon.png -filter Lanczos -resize "${pixels}x${pixels}" \
      -alpha off -type TrueColor -strip "$output"
  fi
done

echo "Logo original nettoyé et icônes Android/iOS générées."
