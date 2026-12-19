#!/bin/zsh
set -euo pipefail

cd "${0:A:h}"
version="1.0.0"
product="All La Public"
release_dir="$PWD/.build/release-$version"
artifacts="$release_dir/artifacts"
zip_name="All-La-Public-$version-macos-arm64.zip"
dmg_name="All-La-Public-$version-macos-arm64.dmg"

fail() { print -u2 "package-release: $*"; exit 1; }

verify_install() {
  (
    local verify_root extracted destination
    [[ -f "$artifacts/$zip_name" ]] || fail "missing $artifacts/$zip_name; package first"
    verify_root="$(mktemp -d "${TMPDIR:-/tmp}/all-la-install-check.XXXXXX")"
    trap 'rm -rf "$verify_root"' EXIT
    ditto -x -k "$artifacts/$zip_name" "$verify_root/unpacked"
    extracted="$verify_root/unpacked/All-La-Public-$version"
    destination="$verify_root/Applications/$product.app"
    ALL_LA_INSTALL_DESTINATION="$destination" "$extracted/Install.command"
    [[ -d "$destination" ]] || fail "installer did not create its staged destination"
    codesign --verify --strict --verbose=2 "$destination"
    if ALL_LA_INSTALL_DESTINATION="$destination" "$extracted/Install.command" >/dev/null 2>&1; then
      fail "installer replaced an existing app"
    fi
    print 'Installer override and existing-app protection verified.'
  )
}

if [[ "${1:-}" == "--verify-install" ]]; then
  verify_install
  exit 0
elif [[ $# -ne 0 ]]; then
  fail "usage: $0 [--verify-install]"
fi

[[ "$(uname -s)" == "Darwin" ]] || fail 'macOS is required'
[[ "$(uname -m)" == "arm64" ]] || fail 'this release is for Apple Silicon (arm64)'
command -v hdiutil >/dev/null || fail 'hdiutil is required'
command -v rg >/dev/null || fail 'ripgrep is required for the privacy scan'

# A disposable home prevents developer settings or credentials from entering the build.
mkdir -p "$PWD/.build"
clean_home="$(mktemp -d "${TMPDIR:-/tmp}/all-la-public-home.XXXXXX")"
trap 'rm -rf "$clean_home"' EXIT
stage_root="$(mktemp -d "$PWD/.build/release-stage.XXXXXX")"
trap 'rm -rf "$clean_home" "$stage_root"' EXIT
mkdir -p "$artifacts"
[[ ! -e "$artifacts/$zip_name" && ! -e "$artifacts/$dmg_name" && ! -e "$artifacts/SHA256SUMS" ]] || fail 'release artifact names already exist; preserve them or move them before packaging'
HOME="$clean_home" CLANG_MODULE_CACHE_PATH="$clean_home/module-cache" ./build.sh

app="$PWD/.build/$product.app"
[[ -d "$app" ]] || fail 'build did not produce the app bundle'
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist" | grep -qx "$version" || fail 'unexpected app version'
codesign --verify --strict --verbose=2 "$app"

# Check both the tracked source and the deliverable for the builder's private path.
if git ls-files -z | xargs -0 rg -l -F "$HOME" 2>/dev/null; then
  fail 'tracked source contains the current user home path'
fi
if rg -a -l -F "$HOME" "$app" 2>/dev/null || rg -a -l -F "/Users/$USER" "$app" 2>/dev/null; then
  fail 'app bundle contains a private user path'
fi
if rg -a -l -F "$PWD" "$app" 2>/dev/null; then
  fail 'app bundle contains the checkout path'
fi

package_root="$stage_root/All-La-Public-$version"
mkdir -p "$package_root"
ditto "$app" "$package_root/$product.app"
cp Install.command README.md README.ko.md CHANGELOG.md "$package_root/"
chmod +x "$package_root/Install.command"
if rg -l -F "$HOME" "$package_root" 2>/dev/null; then
  fail 'release documents contain the current user home path'
fi
ditto -c -k --keepParent "$package_root" "$artifacts/$zip_name"
hdiutil create -quiet -volname "All La Public $version" -srcfolder "$package_root" -ov -format UDZO "$artifacts/$dmg_name"
hdiutil imageinfo "$artifacts/$dmg_name" >/dev/null
(cd "$artifacts" && shasum -a 256 "$zip_name" "$dmg_name" > SHA256SUMS)
verify_install
print "Artifacts: $artifacts"
