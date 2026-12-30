#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../ios"
umask 077
mkdir -p Private
if [[ ! -d .build/tailcat/swift/CTailcat.xcframework ]]; then
  bash ../scripts/tailcat.sh
fi
case "$1" in
  preview)
    # Never copy a real profile into a demo.
    if [[ -s Private/PV.sealed ]]; then echo "Use a fresh checkout for previews."; exit 1; fi
    touch Private/PV.sealed
    ;;
  pair)
    test -f Private/site.json && test -f Private/lan-ca.der || { echo "Missing local settings or CA"; exit 1; }
    if [[ -f Private/PV.sealed && ! -s Private/PV.sealed ]]; then unlink Private/PV.sealed; fi
    swift build --product PairWindow
    read -rs -p "Nginx password for pv: " password
    printf '\n'
    printf '%s\n' "$password" | swift run --skip-build PairWindow pair
    unset password
    ;;
  check) exec swift run PairWindow check ;;
  project) test -s Private/PV.sealed || { echo "Pair first"; exit 1; } ;;
  *) echo "Usage: bash scripts/ios.sh preview|pair|project|check"; exit 1 ;;
esac
swift Tools/Icon.swift
xcodegen generate
