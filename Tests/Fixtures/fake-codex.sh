#!/bin/bash
set -eu
while IFS= read -r line; do
  case "$line" in
    *'"id"'*) id="$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')" ;;
    *) continue ;;
  esac
  case "$line" in
    *'"initialize"'*) printf '{"id":%s,"result":{"userAgent":"mock"}}\n' "$id" ;;
    *'"account/rateLimits/read"'*)
      case "${MYAI_MOCK_MODE:-reconnect}" in
        timeout)
          while IFS= read -r _; do :; done
          exit 0
          ;;
        offline)
          printf '{"id":%s,"error":{"code":-32603,"message":"error sending request"}}\n' "$id"
          ;;
        unauthenticated)
          printf '{"id":%s,"error":{"code":-32603,"message":"generic failure"}}\n' "$id"
          ;;
        reconnect)
          if [[ ! -e "$MYAI_MOCK_MARKER" ]]; then
            : > "$MYAI_MOCK_MARKER"
            exit 0
          fi
          printf '{"method":"account/rateLimits/updated","params":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":20,"windowDurationMins":300}}}}\n'
          printf '{"id":%s,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":21,"windowDurationMins":300}}}}\n' "$id"
          ;;
      esac
      ;;
    *'"account/read"'*) printf '{"id":%s,"result":{"account":null,"requiresOpenaiAuth":true}}\n' "$id" ;;
  esac
done
