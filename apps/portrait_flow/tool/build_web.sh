#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
flutter pub get
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT HUP INT TERM
dart compile js -O2 --no-source-maps tool/image_worker.dart -o "$scratch/image-worker.js"
cp "$scratch/image-worker.js" web/image-worker.js
flutter build web --no-pub --no-web-resources-cdn --web-content-hash "$@"
