#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
source_app="$PWD/All La Public.app"
if [[ ! -d "$source_app" ]]; then
  source_app="$PWD/.build/All La Public.app"
fi
if [[ ! -d "$source_app" ]]; then
  print -u2 'All La Public.app was not found beside this installer.'
  print -u2 'Extract the release ZIP completely, then run Install.command again.'
  exit 1
fi
destination="${ALL_LA_INSTALL_DESTINATION:-$HOME/Applications/All La Public.app}"
if [[ "$destination" != /* || "$destination" == "/" ]]; then
  print -u2 'ALL_LA_INSTALL_DESTINATION must be an absolute app path.'
  exit 1
fi
if [[ -e "$destination" ]]; then
  print -u2 "Refusing to replace an existing app: $destination"
  print -u2 'Move the existing app yourself, then run this command again.'
  exit 2
fi
parent="${destination:h}"
mkdir -p "$parent"
stage="$(mktemp -d "$parent/.all-la-install.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto "$source_app" "$stage/All La Public.app"
codesign --verify --strict --verbose=2 "$stage/All La Public.app"
plutil -extract CFBundleShortVersionString raw "$stage/All La Public.app/Contents/Info.plist" | grep -qx '1.0.0'
mv "$stage/All La Public.app" "$destination"
print "Installed: $destination"
