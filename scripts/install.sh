#!/bin/bash
set -euo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$script_dir/bundle-common.sh"

built="$(cd "$script_dir/.." && pwd)/build/My AI Usage.app"
if [[ ! -e "$built" ]]; then "$script_dir/build.sh"; fi
is_my_app "$built" || { echo "Bundle de compilação inválido." >&2; exit 1; }
/usr/bin/codesign --verify --strict "$built"

mkdir -p "$HOME/Applications"
if [[ -e "$installed" || -L "$installed" ]]; then
  is_my_app "$installed" || { echo "O destino está ocupado por outro item." >&2; exit 1; }
fi
stage="$(mktemp -d "$HOME/Applications/.myaiusage.XXXXXXXX")"
cleanup() {
  if [[ -d "$stage/previous.app" && ! -e "$installed" && ! -L "$installed" ]]; then
    if ! mv "$stage/previous.app" "$installed"; then
      printf 'Backup preservado em %s\n' "$stage/previous.app" >&2
      return
    fi
  fi
  rm -rf "$stage"
}
trap cleanup EXIT
/usr/bin/ditto "$built" "$stage/new.app"
/usr/bin/codesign --verify --strict "$stage/new.app"
quit_app "$installed" "$built"
if [[ -d "$installed" ]]; then mv "$installed" "$stage/previous.app"; fi
mv "$stage/new.app" "$installed"
if ! /usr/bin/codesign --verify --strict --verbose=2 "$installed"; then
  mv "$installed" "$stage/failed.app"
  exit 1
fi
printf 'Instalado em %s\n' "$installed"
