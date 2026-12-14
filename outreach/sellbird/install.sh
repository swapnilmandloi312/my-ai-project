#!/usr/bin/env bash
set -euo pipefail

bundle_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
checkout="${1:?Usage: bash install.sh /path/to/sellbird-checkout}"
cd -- "$checkout"

if [[ ! -f sellbird/config.py || ! -f sellbird.yaml ]]; then
  echo 'Point this script at a Sellbird source checkout.' >&2
  exit 1
fi

config=sellbird.local.yaml
rules=skills/swapnil-ai-labs-outreach.md
if [[ -e "$config" || -L "$config" || -e "$rules" || -L "$rules" ]]; then
  echo 'Use a fresh checkout or move the existing local campaign files first.' >&2
  exit 1
fi

mkdir -p skills
cp -- "$bundle_dir/email-rules.md" "$rules"
cp -- "$bundle_dir/sellbird.local.yaml" "$config"
printf '%s\n' "Installed $config and $rules."
