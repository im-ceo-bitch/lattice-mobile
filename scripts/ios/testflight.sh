#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  for x in /Applications/Xcode-26.6.app /Applications/Xcode.app "$HOME/Desktop/Xcode.app"; do
    if [[ -x "$x/Contents/Developer/usr/bin/xcodebuild" ]]; then
      export DEVELOPER_DIR="$x/Contents/Developer"
      break
    fi
  done
fi
export PYTHONDONTWRITEBYTECODE=1
config="$HOME/Library/Application Support/LatticeMobile"
if [[ ! -x "$config/venv/bin/python" ]]; then
  mkdir -p "$config"
  python3.11 -m venv "$config/venv"
  "$config/venv/bin/python" -m pip install 'requests==2.32.5' 'PyJWT==2.15.1' 'cryptography==48.0.1'
fi
exec /usr/bin/caffeinate -i "$config/venv/bin/python" scripts/ios/release.py "$@"
