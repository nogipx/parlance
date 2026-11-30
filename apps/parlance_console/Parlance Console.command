#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
fvm flutter build macos --release
exec open "$PWD/build/macos/Build/Products/Release/parlance_console.app"
