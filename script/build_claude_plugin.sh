#!/usr/bin/env bash
# Packs claude-plugin/ into Capybara.plugin, the file Claude takes in its "Upload a plugin" window (a zip with
# .claude-plugin/plugin.json at its root; Claude accepts .plugin and .zip).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
destination="${1:-$root/dist/Capybara.plugin}"
if [[ "$destination" != /* ]]; then
  destination="$PWD/$destination"
fi
staging="$(mktemp -d "${TMPDIR:-/tmp}/capybara-plugin.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT

cd "$root/claude-plugin"
zip -q -r -X "$staging/Capybara.plugin" .claude-plugin README.md scripts skills -x '*.DS_Store' '*__pycache__*' '*.pyc'
unzip -tqq "$staging/Capybara.plugin"
entries="$(unzip -Z1 "$staging/Capybara.plugin")"
grep -qx '.claude-plugin/plugin.json' <<<"$entries" \
  || { echo "Capybara.plugin has no .claude-plugin/plugin.json at its root" >&2; exit 1; }
mkdir -p "$(dirname "$destination")"
mv "$staging/Capybara.plugin" "$destination"
printf '%s\n' "$destination"
