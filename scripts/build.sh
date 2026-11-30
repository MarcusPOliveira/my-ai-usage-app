#!/bin/bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

root="$PWD"
app="$root/build/My AI Usage.app"
mkdir -p "$root/build"
stage="$(mktemp -d "$root/build/.package.XXXXXXXX")"
cleanup() {
  if [[ -d "$stage/previous.app" && ! -e "$app" && ! -L "$app" ]]; then
    if ! mv "$stage/previous.app" "$app"; then
      printf 'Backup preservado em %s\n' "$stage/previous.app" >&2
      return
    fi
  fi
  rm -rf "$stage"
}
trap cleanup EXIT

if xcodebuild -version >/dev/null 2>&1; then
  xcodebuild -project MyAIUsage.xcodeproj -scheme MyAIUsage -configuration Release \
    -derivedDataPath "$root/build/DerivedData" build
  /usr/bin/ditto "$root/build/DerivedData/Build/Products/Release/My AI Usage.app" "$stage/My AI Usage.app"
else
  echo "Xcode completo indisponível. Compilando Release com Swift Package Manager."
  swift build -c release
  binary="$(swift build -c release --show-bin-path)/MyAIUsage"
  contents="$stage/My AI Usage.app/Contents"
  mkdir -p "$contents/MacOS" "$contents/Resources"
  install -m 755 "$binary" "$contents/MacOS/MyAIUsage"
  cp MyAIUsage/Resources/Info.plist "$contents/Info.plist"
  cp MyAIUsage/Resources/*.pdf MyAIUsage/Resources/Lobe-Icons-LICENSE.txt "$contents/Resources/"
  /usr/bin/codesign --force --sign - --timestamp=none --options runtime "$stage/My AI Usage.app"
fi

/usr/bin/codesign --verify --strict --verbose=2 "$stage/My AI Usage.app"
if [[ -e "$app" || -L "$app" ]]; then
  [[ ! -L "$app" && -f "$app/Contents/Info.plist" ]] &&
    [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")" == com.myaiusage.mac ]] ||
    { echo "Destino de compilação ocupado por outro item." >&2; exit 1; }
  mv "$app" "$stage/previous.app"
fi
mv "$stage/My AI Usage.app" "$app"
printf '%s\n' "$app"
