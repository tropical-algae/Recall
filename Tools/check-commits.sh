#!/bin/bash
set -euo pipefail
range=${1:?Expected a Git revision range}
prefix='Merge pull request #'

# Commitizen matches prefixes by text alone. Reserve this one for actual merges.
subjects=$(git log --no-merges --format=%s "$range")
if grep -q "^[[:space:]]*$prefix" <<< "$subjects"; then
    echo "Only merge commits may start with '$prefix'." >&2
    exit 1
fi
cz check --rev-range "$range" --allowed-prefixes "$prefix"
