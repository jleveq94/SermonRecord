#!/bin/bash
# Checks that every file attached to a release is in the disk image too.
# usage: disk-image-files-test.sh LIST FILE... (LIST is written by build-dmg.sh)
set -euo pipefail
list=$1
shift
for file in "Read Me First.txt" "Allow SermonRecord to Open.command" "$@"; do
  grep -Fxq -- "$file" "$list" || { echo "::error::$file is missing from the disk image"; exit 1; }
done
echo "Disk image has all $# extra files, the readme and the helper"
