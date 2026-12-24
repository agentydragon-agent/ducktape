#!/usr/bin/env bash
set -euo pipefail
runner="$(rlocation "$1")"
exec "$runner" "${@:2}"
