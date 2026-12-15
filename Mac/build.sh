#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
driver="$1"
out="$2"
signer="${3:--}"
mkdir -p "$out"
echo "57b540f27a3e29c37e310e01bee0fdfab76733087e47f997ef9dccf851400dcf  $driver" | shasum -c -a 256
pkgutil --check-signature "$driver" >/dev/null
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Relay.app"
c="$app/Contents"
mkdir -p "$c"/{MacOS,Helpers,Resources} "$tmp/Relay.iconset"
cp Info.plist "$c/"
if [[ -n "${RELAY_BRIDGE_HOST:-}" ]]; then
  [[ "$RELAY_BRIDGE_HOST" =~ ^[a-z0-9-]+[.][a-z0-9-]+[.]workers[.]dev$ ]] || exit 2
  plutil -insert RelayBridgeHost -string "$RELAY_BRIDGE_HOST" "$c/Info.plist"
fi
cp "$driver" "$c/Resources/BlackHole2ch.pkg"
cp ../ThirdParty.txt "$c/Resources/"
cp Icon.swift.txt "$tmp/icon.swift"
swift "$tmp/icon.swift" "$tmp/Relay.iconset"
iconutil -c icns "$tmp/Relay.iconset" -o "$c/Resources/Relay.icns"
(cd ../Host && go build -trimpath -o "$c/Helpers/relay-host" .)
swiftc -O -target arm64-apple-macos14 *.swift -o "$c/MacOS/Relay"
codesign --force --sign "$signer" --timestamp=none --identifier local.relay.mac.helper "$c/Helpers/relay-host"
codesign --force --sign "$signer" --timestamp=none "$app"
codesign --verify --deep --strict "$app"
ditto "$app" "$out/Relay.app"
productbuild --component "$app" /Applications --identifier local.relay.mac.installer --version 0.4.0 "$out/Relay-Installer.pkg"
