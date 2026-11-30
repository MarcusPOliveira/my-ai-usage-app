#!/bin/bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

developer_dir="${DEVELOPER_DIR:-$(xcode-select -p)}"
plugin="$developer_dir/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if ! xcodebuild -version >/dev/null 2>&1 && [[ -f "$plugin" ]]; then
  # This CLT layout ships Swift Testing's macros outside the default plugin search path.
  swift test -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
else
  swift test "$@"
fi
