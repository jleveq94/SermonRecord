#!/bin/bash
# Checks CHANGELOG.md, and publish-notes.sh against a stand-in for GitHub.
set -euo pipefail
cd "$(dirname "$0")"
python3 release-notes.py check
fail() { echo "error: $1"; exit 1; }
./version.sh "$(python3 release-notes.py version)" >/dev/null || fail "the newest version should work as a release tag"
[[ "$(python3 release-notes.py title v1.1.3)" == "v1.1.3: Easier installation" ]] || fail "wrong title"
[[ "$(python3 release-notes.py title V1.1.3)" == "v1.1.3: Easier installation" ]] || fail "a capital V should work too"
python3 release-notes.py notes v1.1.3 | grep -q "disk image installer" || fail "wrong notes"
if python3 release-notes.py notes v1.1.3 | grep -q "^## "; then fail "notes run into the next version"; fi
[[ "$(python3 release-notes.py title v99.0.0)" == "v99.0.0: "* ]] || fail "no fallback for an unlisted version"

temp=$(mktemp -d); trap 'rm -rf "$temp"' EXIT
cat > "$temp/gh" <<'GH'
#!/bin/bash
if [[ "$2" == -X ]]; then printf '%s\n' "$@" > "$SENT"; else echo "$RELEASE"; fi
GH
chmod +x "$temp/gh"
export PATH="$temp:$PATH" SENT="$temp/sent" GH_REPO=someone/something
try() { export RELEASE=$1; rm -f "$SENT"; ./publish-notes.sh v1.1.3 > /dev/null; touch "$SENT"; }
try '{"id":1,"name":"","body":null}'
grep -q "^name=v1.1.3: Easier" "$SENT" && grep -q "^body=" "$SENT" || fail "an empty release should be filled in"
try '{"id":1,"name":"v1.1.3","body":""}'
grep -q "^name=" "$SENT" || fail "a title that is only the tag should be replaced"
try '{"id":1,"name":"My title","body":""}'
if grep -q "^name=" "$SENT"; then fail "a typed title must be kept"; fi
grep -q "^body=" "$SENT" || fail "notes should still be filled in"
try '{"id":1,"name":"My title","body":"My notes"}'
[[ ! -s "$SENT" ]] || fail "typed notes must be kept"
echo "Release notes script OK"
