#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
app="$PWD/build/macos/Build/Products/Release/DiPlayer.app/Contents/MacOS/DiPlayer"
while IFS= read -r pid; do
  if [[ "$(ps -p "$pid" -o comm=)" == "$app" ]]; then kill "$pid"; fi
done < <(pgrep -x DiPlayer || true)
exec tool/build_macos.sh --run
