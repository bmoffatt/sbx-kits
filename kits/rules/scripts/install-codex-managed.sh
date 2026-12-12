#!/bin/sh
# Run as root at kit install time. The registered scripts live in the root-owned kit tree.
set -eu

settings=$1
root=/usr/local/lib/sbx-rules
src=$(CDPATH= cd "$(dirname "$0")/.." && pwd)/hooks/codex.json
mkdir -p "$(dirname "$settings")"
input=/dev/null
if [ -e "$settings" ]; then
    input=$settings
fi
tmp=$(mktemp "$settings.XXXXXX")
trap 'rm -f "$tmp"' EXIT

jq -es --arg root "$root" --slurpfile manifest "$src" '
  if length == 0 then {} elif length == 1 then first else error("expected one JSON object") end
  | if type == "object" then . else error("expected a JSON object") end
  | reduce ($manifest[0].hooks | to_entries[]) as $event (.;
      reduce $event.value[] as $group (.;
        ($group | .hooks |= map(
          .command |= (gsub("\\$\\{PLUGIN_ROOT\\}"; $root) | sub("^bash "; "/bin/bash "))
          | if $event.key == "SessionStart"
            then .command = ("PLUGIN_ROOT=" + $root + " " + .command)
            else .
            end
        )) as $new
        | .hooks[$event.key] as $existing
        | ($new.hooks | map(.command as $command | select(
          any($existing[]?.hooks[]?; .type == "command" and .command == $command) | not
        ))) as $missing
        | if $missing == [] then . else .hooks[$event.key] += [$new | .hooks = $missing] end
      )
    )
' "$input" > "$tmp"
if ! cmp -s "$tmp" "$settings"; then
    chmod 0644 "$tmp"
    mv "$tmp" "$settings"
fi
