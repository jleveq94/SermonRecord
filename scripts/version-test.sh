#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
expect() { got=$(./version.sh "$1" 2>/dev/null || echo refused); [[ "$got" == "$2" ]] || { echo "error: '$1' gave '$got', expected '$2'"; exit 1; }; }
expect "" 0.0.0
expect v1.2.0 1.2.0
expect V1.2.0 1.2.0
expect v1.2 1.2
expect v10.20.30-beta.1 10.20.30
expect 1.2.0 refused
expect vNext refused
expect v1.2.0.4 refused
echo "Version tags OK"
