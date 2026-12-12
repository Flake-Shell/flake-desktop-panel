#!/usr/bin/env bash
# Installs the Flutter SDK and links `flutter` and `dart` into /usr/local/bin.
# For CI and for distributions without a Flutter package. The SDK comes from
# git, as there are no release archives for Linux on arm64.
#
# Usage: scripts/install_flutter.sh [SDK_DIR] [BIN_DIR]
set -euo pipefail

# pubspec.lock pins packages that come with the SDK: update both together.
version=3.50.3
sdk="${1:-/opt/flutter}"
bin="${2:-/usr/local/bin}"

git clone --quiet --depth 1 --branch "$version" https://github.com/flutter/flutter.git "$sdk"
"$sdk/bin/flutter" precache --linux

install -d "$bin"
ln -sf "$sdk/bin/flutter" "$sdk/bin/dart" "$bin/"
echo "Installed Flutter $version in $sdk"
