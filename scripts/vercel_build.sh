#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ ! -d flutter ]]; then
  git clone https://github.com/flutter/flutter.git --branch 3.38.5 --depth 1 flutter
fi

export PATH="$PWD/flutter/bin:$PATH"
flutter config --enable-web
flutter pub get
flutter build web --release --no-wasm-dry-run
