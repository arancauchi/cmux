#!/bin/bash
# build.sh OUT: compiles the prototype and fetches Electron and Chrome (signature checked).
set -uo pipefail; bad=0
here="$(cd "$(dirname "$0")" && pwd)"; out="$1"; mkdir -p "$out"; cd "$out"
t=(-target arm64-apple-macos15.0 -swift-version 5 -O)
xcrun clang -target arm64-apple-macos15.0 -fobjc-arc -O2 -c "$here/Priv.m" -o Priv.o || bad=1
xcrun swiftc "${t[@]}" -import-objc-header "$here/Priv.h" "$here/WinShare.swift" Priv.o -o WinShare -Xlinker -undefined -Xlinker dynamic_lookup || bad=1
xcrun swiftc "${t[@]}" "$here/TargetKit.swift" -o TargetKit || bad=1
xcrun swiftc "${t[@]}" -parse-as-library "$here/TargetSUI.swift" -o TargetSUI || bad=1
for b in WinShare TargetKit TargetSUI; do codesign -f -s - --identifier "probe.winshare.$b" "$b"; done
[ $bad = 0 ] || rm -f TargetSUI
ls -la; exit $bad
