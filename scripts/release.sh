#!/usr/bin/env bash
# Check the project locally, then prepare the next ISO-week release and push its
# commit and annotated tag together. Forgejo only builds, signs and publishes.
set -euo pipefail

if (( $# != 0 )); then
    printf 'Usage: scripts/release.sh\n' >&2
    exit 2
fi
cd "$(git rev-parse --show-toplevel)"
source scripts/version.sh
if [[ "$(git branch --show-current)" != main ]]; then
    printf 'Releases must be created from main\n' >&2
    exit 1
fi
if [[ -n "$(git status --porcelain --untracked-files=normal)" ]]; then
    printf 'Commit working-tree changes before creating a release\n' >&2
    exit 1
fi
remote_main=$(git ls-remote --heads origin refs/heads/main)
git merge-base --is-ancestor "${remote_main%%$'\t'*}" HEAD

current=$(cat VERSION)
latest=$(arche_version_code "$current")
if [[ "$(sed -n 's/^version: //p' pubspec.yaml)" != "$current+$latest" ]]; then
    printf 'VERSION and pubspec.yaml disagree\n' >&2
    exit 1
fi
local_tags=$(git tag --list)
remote_tags=$(git ls-remote --tags --refs origin)
year=$(date +%G)
iso_week=$(date +%V)
week=$((10#$iso_week))
weekly_id=0
while IFS= read -r candidate; do
    if [[ "$candidate" =~ $arche_calendar ]]; then
        candidate_year=${BASH_REMATCH[1]}
        candidate_week=${BASH_REMATCH[2]}
        candidate_id=${BASH_REMATCH[3]}
        code=$((candidate_year * 1000000 + candidate_week * 10000 + candidate_id))
        if (( code > latest )); then latest=$code; fi
        if (( candidate_year == year && candidate_week == week && candidate_id > weekly_id )); then
            weekly_id=$candidate_id
        fi
    fi
done < <(printf '%s\n%s\n%s\n' "$current" "$local_tags" "$(sed 's|^.*refs/tags/||' <<< "$remote_tags")")
tag="$year.$week.$((weekly_id + 1))"
code=$(arche_version_code "$tag")
if (( code <= latest )); then
    printf 'Current ISO week would create an older release\n' >&2
    exit 1
fi

if ! awk -v tag="$tag" '
    /^## / { section = ($0 == "## [Unreleased]") }
    section && /^## / { placeholders++ }
    section && /^- [^[:space:]]/ { notes++ }
    /^## / && index($0, "## [" tag "]") == 1 { duplicate++ }
    END { exit !(placeholders == 1 && notes && !duplicate) }
' CHANGELOG.md; then
    printf 'Provide one nonempty Unreleased section in CHANGELOG.md\n' >&2
    exit 1
fi

scripts/check.sh

dated_tag="## [$tag] - $(date +%F)"
prepared=$(mktemp)
trap 'rm -f -- "$prepared"' EXIT
awk -v heading="$dated_tag" '
    $0 == "## [Unreleased]" { print; print ""; print heading; next }
    { print }
' CHANGELOG.md > "$prepared"
cat "$prepared" > CHANGELOG.md
printf '%s\n' "$tag" > VERSION
sed -i "s/^version: .*/version: $tag+$code/" pubspec.yaml
git add VERSION CHANGELOG.md pubspec.yaml
git commit -m "Release $tag"
git tag -a "$tag" -m "Release $tag"
git push --atomic origin HEAD:refs/heads/main "refs/tags/$tag"
printf 'Release %s pushed to Forgejo\n' "$tag"
