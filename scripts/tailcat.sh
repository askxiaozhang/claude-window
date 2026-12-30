#!/bin/bash
# Build the same pinned source for the phone or the Linux gateway.
set -euo pipefail
cd "$(dirname "$0")/.."
rev=99a157626aa205966c71d416d581069b551a178e
dir=ios/.build/tailcat
if [[ ! -d $dir/.git ]]; then
  git init -q "$dir"
fi
if ! git -C "$dir" cat-file -e "$rev^{commit}" 2>/dev/null; then
  git -C "$dir" fetch --depth 1 https://github.com/tailscale/tailcat.git "$rev"
fi
git -C "$dir" checkout -q --detach "$rev"
git -C "$dir" diff --quiet HEAD -- || { echo "Dirty Tailcat source" >&2; exit 1; }
case "$(uname -s)" in
  Darwin) make -C "$dir/swift" -j2 xcframework ;;
  Linux) out="$PWD/server/tailcat/tailcat"
         (cd "$dir"; go build -tags "$(cat build-tags.txt)" -o "$out" ./cmd/tailcat) ;;
  *) exit 1 ;;
esac
