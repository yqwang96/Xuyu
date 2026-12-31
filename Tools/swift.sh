#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/cache/swift"
mkdir -p .build/cache/swiftpm .build/cache/conf .build/cache/security
cmd="$1"
shift
if [[ "$cmd" = test && "$(xcode-select -p)" = /Library/Developer/CommandLineTools && -z "${DEVELOPER_DIR:-}" ]]; then
  support=/Library/Developer/CommandLineTools/Library/Developer
  set -- "$@" -Xswiftc "-F$support/Frameworks" -Xlinker "-F$support/Frameworks" -Xlinker -rpath -Xlinker "$support/Frameworks" -Xlinker -rpath -Xlinker "$support/usr/lib"
fi
exec swift "$cmd" --cache-path "$PWD/.build/cache/swiftpm" --config-path "$PWD/.build/cache/conf" --security-path "$PWD/.build/cache/security" "$@"
