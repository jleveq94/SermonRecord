#!/bin/bash
# Turns a release tag into an app version: v1.2.0 and v1.2.0-beta.1 both give 1.2.0. No tag gives 0.0.0.
set -euo pipefail
tag=${1:-}
if [[ -z "$tag" ]]; then
  echo 0.0.0
elif [[ "$tag" =~ ^[vV]([0-9]+\.[0-9]+(\.[0-9]+)?)(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "${BASH_REMATCH[1]}"
else
  echo "error: release tag '$tag' should look like v1.2.0" >&2
  exit 1
fi
