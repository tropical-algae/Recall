#!/bin/bash
# No remotes or credentials. Exercise the same Git object format as Recall.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export RUNNER_TEMP="$tmp" GITHUB_OUTPUT="$tmp/out" GITHUB_STEP_SUMMARY="$tmp/summary"
git init --quiet --initial-branch=main --object-format=sha256 "$tmp/repo"
cd "$tmp/repo"
git config user.name "Release test"
git config user.email "release-test@example.invalid"
git config commit.gpgSign false
git config tag.gpgSign false
git config core.hooksPath /dev/null
commit() { git commit -q --allow-empty -m "$@"; }
prepare() {
    : > "$GITHUB_OUTPUT"
    : > "$GITHUB_STEP_SUMMARY"
    bash "$root/Tools/prepare-release.sh" "$@"
}
expect_release() {
    prepare "${3:-auto}" false
    grep -Fxq "tag=v$1" "$GITHUB_OUTPUT"
    grep -Fxq "MARKETING_VERSION = $1" Config/Version.xcconfig
    grep -Fxq "CURRENT_PROJECT_VERSION = $2" Config/Version.xcconfig
    grep -Fq "## v$1 " CHANGELOG.md
    grep -Fq "## v$1 " "$RUNNER_TEMP/recall-notes.md"
    [[ $(grep -c '^## ' "$RUNNER_TEMP/recall-notes.md") == 1 ]]
    if grep -q 'Running hook' "$RUNNER_TEMP/recall-notes.md"; then exit 1; fi
    [[ $(git tag --points-at HEAD) == "v$1" ]]
    [[ $(git log -1 --format=%s) == "chore(release): v$1" ]]
    [[ -z $(git status --porcelain) ]]
}
expect_no_release() {
    local previous
    previous=$(git rev-parse HEAD)
    prepare auto false
    [[ ! -s "$GITHUB_OUTPUT" && -z $(git status --porcelain) && $(git rev-parse HEAD) == "$previous" ]]
}

commit 'Initial commit'
mkdir Config
cp "$root/.cz.toml" .
printf 'MARKETING_VERSION = 1.0.0\nCURRENT_PROJECT_VERSION = 1\n' > Config/Version.xcconfig
printf '# Changelog\n' > CHANGELOG.md
git add Config .cz.toml CHANGELOG.md
commit 'feat: launch apps with arrow keys'
start=$(git rev-parse HEAD)
prepare auto true
[[ $(git rev-parse HEAD) == "$start" && -z $(git tag) && ! -s "$GITHUB_OUTPUT" ]]
grep -Fq 'v1.0.0' "$GITHUB_STEP_SUMMARY"
expect_release 1.0.0 1
tagged=$(git rev-parse HEAD)
prepare retry true
[[ ! -s "$GITHUB_OUTPUT" && $(git rev-parse HEAD) == "$tagged" && -z $(git status --porcelain) ]]
grep -Fq '## v1.0.0 ' "$GITHUB_STEP_SUMMARY"
expect_release 1.0.0 1 retry
expect_no_release
commit 'docs: describe installation' -m 'feature: example'
expect_no_release
if prepare retry false >"$tmp/retry.log" 2>&1; then echo 'Unexpected retry after main advanced' >&2; exit 1; fi
grep -q 'Retry requires' "$tmp/retry.log"
commit 'fix(hud): keep the panel aligned'
expect_release 1.0.1 2
commit 'perf: cache icons'
expect_release 1.0.2 3
commit 'fix: restore focus after editing'
git switch -q -c feat/reorder
commit 'feat(commands): reorder favorites'
git switch -q main
git merge -q --no-ff feat/reorder -m 'Merge pull request #3 from contributor/feat/reorder' -m 'feat(commands): reorder favorites'
expect_release 1.1.0 4
[[ $(grep -c 'reorder favorites' "$RUNNER_TEMP/recall-notes.md") == 1 ]]
commit 'feat!: replace legacy bindings'
expect_release 2.0.0 5
commit 'refactor(storage): simplify command storage' -m 'BREAKING CHANGE: migrate existing profiles'
expect_release 3.0.0 6
grep -Fq 'migrate existing profiles' "$RUNNER_TEMP/recall-notes.md"
commit 'chore: refresh assets'
expect_release 3.0.1 7 patch
git switch -q -c invalid
commit 'invalid message'
git switch -q main
git merge -q --no-ff invalid -m 'Merge pull request #4 from contributor/invalid'
if prepare auto false >"$tmp/invalid.log" 2>&1; then echo 'Unexpected success for invalid commit' >&2; exit 1; fi
grep -q 'invalid message' "$tmp/invalid.log"
commit 'Merge pull request #5 from contributor/fake'
if bash "$root/Tools/check-commits.sh" 'HEAD^..HEAD' >"$tmp/fake.log" 2>&1; then
    echo 'Expected a real merge' >&2
    exit 1
fi
grep -q 'Only merge commits' "$tmp/fake.log"
[[ $(git tag | wc -l | tr -d ' ') == 7 ]]
echo 'Release checks passed'
