#!/bin/sh
# Builds the web app (../design) and puts it in the iPhone app, which serves it to a computer
# on the same Wi-Fi ("Edit on a computer"). Run it again after changing anything in design/.
# Needs Node 24 and pnpm. The admin site and the public page stay out.
set -eu
cd "$(dirname "$0")/.."
design="${DESIGN_DIR:-../design}"
web=Packages/HermesSync/Sources/HermesSync/Web

if [ "${1:-}" != "--no-build" ]; then
  (cd "$design" && pnpm install --frozen-lockfile && pnpm exec tsc --noEmit && pnpm exec vite build)
fi

rm -rf "$web/assets"
mkdir -p "$web/assets"
cp "$design"/dist/assets/* "$web/assets/"
rm -f "$web"/assets/admin-*
# link.js and link.css (kept in $web, written by hand) fit the page to the phone.
sed 's|<head>|<head><script src="/link.js"></script><link rel="stylesheet" href="/link.css" />|' \
  "$design/dist/index.html" > "$web/index.html"
grep -q link.js "$web/index.html"
du -sh "$web"
