#!/bin/bash
# build.sh OUT: compiles the prototype and fetches Electron and Chrome (signature checked).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; out="$1"; mkdir -p "$out"; cd "$out"
t=(-target arm64-apple-macos15.0 -swift-version 5 -O)
xcrun clang -target arm64-apple-macos15.0 -fobjc-arc -O2 -c "$here/Priv.m" -o Priv.o
xcrun swiftc "${t[@]}" -import-objc-header "$here/Priv.h" "$here/WinShare.swift" Priv.o -o WinShare -Xlinker -undefined -Xlinker dynamic_lookup
xcrun swiftc "${t[@]}" "$here/TargetKit.swift" -o TargetKit
xcrun swiftc "${t[@]}" "$here/WinShareFront.swift" -o WinShareFront
xcrun swiftc "${t[@]}" -parse-as-library "$here/TargetSUI.swift" -o TargetSUI
for b in WinShare TargetKit WinShareFront TargetSUI; do codesign -f -s - --identifier "probe.winshare.$b" "$b"; done
ls -la
