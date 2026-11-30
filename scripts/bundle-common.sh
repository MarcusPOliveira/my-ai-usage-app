#!/bin/bash

bundle_id="com.myaiusage.mac"
installed="$HOME/Applications/My AI Usage.app"

is_my_app() {
  local path="$1"
  [[ ! -L "$path" && -d "$path" && -f "$path/Contents/Info.plist" ]] &&
    [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$path/Contents/Info.plist" 2>/dev/null)" == "$bundle_id" ]]
}

quit_app() {
  /usr/bin/swift "$script_dir/QuitApp.swift" "$bundle_id" "$@"
}
