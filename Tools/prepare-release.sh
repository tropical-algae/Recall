#!/bin/bash
# Commitizen owns version calculation, the changelog, the release commit and tag.
# Operate on a clean CI checkout only. Never push or contact GitHub from here.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
mode=${1:-auto}
preview=${2:-true}
config=Config/Version.xcconfig
notes=${RUNNER_TEMP:?}/recall-notes.md
version=$(awk '$1 == "MARKETING_VERSION" { print $3 }' "$config")
build=$(awk '$1 == "CURRENT_PROJECT_VERSION" { print $3 }' "$config")
last=$(cz version --project)

fail() { echo "$*" >&2; exit 1; }
[[ $preview == true || $preview == false ]] || fail 'Invalid dry-run option'
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $build =~ ^[1-9][0-9]*$ ]] || fail 'Invalid Xcode version'
[[ -z $(git status --porcelain) ]] || fail 'Use a clean checkout'

# The baseline license commit predates the contribution rules.
base="v$last"
if [[ $last == 0.0.0 ]]; then
    base=$(git rev-list --max-parents=0 HEAD)
    [[ $version == 1.0.0 && $build == 1 ]] || fail 'Expected 1.0.0 (1) on first release'
else
    [[ $last == "$version" ]] || fail 'Version does not match the last release tag'
fi

if [[ $mode == retry ]]; then
    [[ $last != 0.0.0 && $(git rev-parse "$base^{commit}") == "$(git rev-parse HEAD)" ]] ||
        fail 'Retry requires the existing release tag at HEAD'
else
    if [[ $(git rev-parse "$base^{commit}") == "$(git rev-parse HEAD)" ]]; then
        echo 'No changes since the last release.' | tee -a "$GITHUB_STEP_SUMMARY"
        exit 0
    fi
    bash "$(dirname "$0")/check-commits.sh" "$base..HEAD"
    args=(--yes --changelog --git-output-to-stderr)
    if [[ $last == 0.0.0 ]]; then
        [[ $mode == auto || $mode == major ]] || fail 'The first release must be 1.0.0'
        args+=(1.0.0)
    else
        args+=(--check-consistency)
        case "$mode" in
            auto) ;;
            patch|minor|major) args+=(--increment "$(echo "$mode" | tr '[:lower:]' '[:upper:]')") ;;
            *) fail 'Unknown release mode' ;;
        esac
    fi
    if [[ $preview == true ]]; then args+=(--dry-run); fi
    cz bump "${args[@]}" > "$notes" || {
        code=$?
        # Commitizen uses 21 for a range with no release-worthy change.
        if [[ $code == 21 && $mode == auto ]]; then
            echo 'No release needed.' | tee -a "$GITHUB_STEP_SUMMARY"
            exit 0
        fi
        exit "$code"
    }
    if [[ $preview == true ]]; then
        cat "$notes" >> "$GITHUB_STEP_SUMMARY"
        exit 0
    fi
    version=$(cz version --project)
    [[ $(git rev-parse "v$version^{commit}") == "$(git rev-parse HEAD)" ]] || fail 'Wrong release tag'
    grep -Fxq "MARKETING_VERSION = $version" "$config" || fail 'Version stamp failed'
    if [[ $last != 0.0.0 ]]; then
        grep -Fxq "CURRENT_PROJECT_VERSION = $((build + 1))" "$config" || fail 'Build number did not advance'
    fi
    cz check --rev-range HEAD^..HEAD --allowed-prefixes
    [[ -z $(git status --porcelain) ]] || fail 'Uncommitted release changes'
fi

# Publish exactly the committed entry, never the tool's progress messages.
awk '/^## / { if (seen++) exit } seen' CHANGELOG.md > "$notes"
grep -Fq "## v$version " "$notes" || fail 'Missing release notes'
cat "$notes" >> "$GITHUB_STEP_SUMMARY"
if [[ $preview == false ]]; then
    echo "tag=v$version" >> "$GITHUB_OUTPUT"
    echo "version=$version" >> "$GITHUB_OUTPUT"
fi
