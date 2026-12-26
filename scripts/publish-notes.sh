#!/bin/bash
# Gives a GitHub release its title and notes from CHANGELOG.md. Anything someone typed on GitHub is kept.
# usage: publish-notes.sh TAG (needs gh with GH_REPO set)
set -euo pipefail
tag=$1
here=$(cd "$(dirname "$0")" && pwd)
title=$(python3 "$here/release-notes.py" title "$tag")
notes=$(python3 "$here/release-notes.py" notes "$tag")
release=$(gh api "repos/$GH_REPO/releases/tags/$tag")
id=$(jq .id <<<"$release")
name=$(jq -r '.name // ""' <<<"$release")
fields=()
if [[ -z "$name" || "$name" == "$tag" ]]; then fields+=(-f "name=$title"); fi
if [[ -z "$(jq -r '.body // ""' <<<"$release" | tr -d '[:space:]')" ]]; then fields+=(-f "body=$notes"); fi
if ((${#fields[@]})); then gh api -X PATCH "repos/$GH_REPO/releases/$id" "${fields[@]}" --jq '"Updated: \(.name)"'; else echo "Kept the title and notes written on GitHub"; fi
