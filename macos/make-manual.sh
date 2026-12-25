#!/bin/bash
# Makes the manual for the Help menu, one page: make-manual.sh <destination>
# Needs texinfo and ImageMagick.
set -e
SRC=$(cd "$(dirname "$0")/.." && pwd); D=${1:?}
mkdir -p "$D/images"; D=$(cd "$D" && pwd); T=$(mktemp -d)
cp "$SRC"/doc/*.texi "$T"; mkdir "$T/html"; cp -r "$SRC/doc/html/images" "$T/html/"
cd "$T"
# the original has many wrong references, they are only reported
LC_ALL=C texi2any --html --no-split --force --error-limit=100000 -o out.html vice.texi 2>/dev/null
for f in $(grep -o 'src="html/images/[^"]*"' out.html | cut -d'"' -f2 | sort -u); do
  convert "$f" -strip -colors 64 PNG8:"$D/images/$(basename "$f")"
done
cat > style <<'S'
<style type="text/css">
:root {color-scheme: light dark}
body {font: 15px/1.5 -apple-system, sans-serif; max-width: 52em; margin: 2em auto; padding: 0 1.5em}
pre, code, kbd, samp {font-family: Menlo, monospace; font-size: 13px}
img {max-width: 100%; height: auto; background: #fff}
table {border-spacing: 0.6em 0.2em}
</style>
</head>
S
sed -e "s/__VICE_CURRENT_YEAR__/2026/g;s/__VICE_VERSION__/3.11/g" -e 's|src="html/images/|src="images/|g' -e '0,/<\/head>/{/<\/head>/{r style
d}}' out.html > "$D/vice.html"
rm -rf "$T"
