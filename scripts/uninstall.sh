#!/bin/bash
set -euo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$script_dir/bundle-common.sh"

if [[ -e "$installed" || -L "$installed" ]]; then
  is_my_app "$installed" || { echo "O destino está ocupado por outro item." >&2; exit 1; }
  quit_app "$installed"
  rm -rf "$installed"
  echo "My AI Usage removido."
else
  echo "My AI Usage já está desinstalado."
fi
echo "Preferências preservadas. Para removê-las, execute: defaults delete com.myaiusage.mac"
echo 'O cache pode ser removido no Finder em ~/Library/Application Support/MyAIUsage.'
echo 'Se houver um item de início de sessão, remova-o em Ajustes do Sistema › Geral.'
