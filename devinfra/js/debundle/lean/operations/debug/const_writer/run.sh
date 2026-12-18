#!/usr/bin/env bash
set -euo pipefail
runner=$(rlocation "$1")
shift
inputs=()
for input in "$@"; do
  inputs+=("$(rlocation "$input")")
done
exec "$runner" "${inputs[@]}"
