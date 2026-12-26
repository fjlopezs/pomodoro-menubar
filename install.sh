#!/bin/bash
# Builds, installs Pomodoro.app into /Applications and registers it to open at login.
set -euo pipefail
cd "$(dirname "$0")"

./build.sh
pkill -x Pomodoro 2>/dev/null || true
sleep 1
rm -rf /Applications/Pomodoro.app
cp -R build/Pomodoro.app /Applications/
open /Applications/Pomodoro.app --args --enable-login-item
echo "Installed /Applications/Pomodoro.app (opens at login)"
