#!/bin/bash
# Finds a build that already passed for exactly this commit, so that it isn't built again on main or for a release.
# Prints its run number, or nothing if the commit still has to be built.
# usage: find-build.sh COMMIT [RELEASE TAG] (needs gh with GH_REPO set)
set -euo pipefail
commit=$1
tag=${2:-}
here=$(cd "$(dirname "$0")" && pwd)
if [[ -n "$tag" ]]; then
  # The app in the build has the newest version in CHANGELOG.md.
  [[ "$("$here/version.sh" "$tag")" == "$("$here/version.sh" "$(python3 "$here/release-notes.py" version)")" ]] || exit 0
fi
for run in $(gh api "repos/$GH_REPO/actions/workflows/build.yml/runs?head_sha=$commit&status=success&per_page=50" --jq '.workflow_runs[].id'); do
  # Files are kept for 90 days. A run that was itself skipped has none.
  files=$(gh api "repos/$GH_REPO/actions/runs/$run/artifacts?per_page=100" --jq '.artifacts[] | select(.expired | not) | .name')
  if grep -qx SermonRecord <<<"$files" && grep -qx companion-module-sermonrecord <<<"$files" && grep -qx companion-module-ccb <<<"$files"; then
    echo "$run"
    exit 0
  fi
done
