#!/bin/zsh
set -euo pipefail

cd "${0:A:h:h}"
zsh -n build.sh Install.command package-release.sh
./package-release.sh --verify-install
