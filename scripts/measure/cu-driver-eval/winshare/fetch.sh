#!/bin/bash
# fetch.sh OUT PINS: Electron by the repo's pin; Chrome stable, kept only when Google signed it.
set -uo pipefail
out="$1"; pin() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["electron"][sys.argv[2]])' "$2" "$1"; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/e.zip" "$(pin url "$2")" && [ "$(shasum -a 256 "$tmp/e.zip" | cut -d' ' -f1)" = "$(pin sha256 "$2")" ] && mkdir "$tmp/e" && ditto -xk "$tmp/e.zip" "$tmp/e" && ditto "$tmp/e/Electron.app" "$out/Electron.app" && echo electron ok
curl -fsSL --retry 2 -o "$tmp/c.dmg" https://dl.google.com/chrome/mac/universal/stable/GGRO/googlechrome.dmg && hdiutil attach -quiet -nobrowse -readonly -mountpoint "$tmp/m" "$tmp/c.dmg" && { codesign --verify -R='anchor apple generic and certificate leaf[subject.OU] = "EQHXZ8M8AV"' "$tmp/m/Google Chrome.app" && ditto "$tmp/m/Google Chrome.app" "$out/Google Chrome.app" && echo chrome ok; hdiutil detach -quiet "$tmp/m"; }
exit 0
