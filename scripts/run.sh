#!/bin/bash
set -euo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$script_dir/bundle-common.sh"
app="$(cd "$script_dir/.." && pwd)/build/My AI Usage.app"
quit_app "$app" "$installed"
"$script_dir/build.sh"
open -n "$app"
