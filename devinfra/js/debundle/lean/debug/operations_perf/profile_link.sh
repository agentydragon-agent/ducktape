#!/usr/bin/env bash
# Profile one production checkLink per process. Driver arguments: source|target N, or capture 4.
set -euo pipefail
binary=$1
out=$2
gate=l_CoreJS_LinkedBehavior_checkLinkUsing___redArg
hoist=l_CoreJS_initFunctionsIndexed_go
mkdir -p "$out"
nm --defined-only "$binary" | grep -E " ($gate|$hoist)$"

record() {
  local side=$1 size=$2 file="$out/$1-$2"
  valgrind --tool=callgrind --collect-atstart=no --toggle-collect="$gate" \
    --callgrind-out-file="$file" "$binary" "$side" "$size"
  awk '/^summary:/ && $2>0 {collected=1} END {exit !collected}' "$file"
  callgrind_annotate --inclusive=yes --show-percs=no --threshold=100 --tree=both "$file" >"$file.tree"
  # Require a dynamic hoist-pass entry, not merely its symbol in the binary.
  grep -E " \\* +.*:$hoist( |$)" "$file.tree"
  grep -E ' > +.*:l_CoreJS_ScopeIndex_of \(' "$file.tree" || true
}
for size in 256 512 1024; do
  record source "$size"
  record target "$size"
done
record capture 4
