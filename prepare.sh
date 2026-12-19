#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
term="Sources/SwiftTerm"
if [[ ! -f "$term/SwiftTermTerminfo.swift" ]]; then
  mkdir -p .build
  swiftc -parse-as-library Sources/SwiftTermBuildInfoGenerator/*.swift -o .build/termgen
  .build/termgen "$PWD" "$term/SwiftTermBuildInfo.swift" "$term/SwiftTermTerminfo.swift"
fi
