#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK_SRC="$REPO_DIR/.githooks/pre-push"
TMP_BASE="$(mktemp -d)"
trap 'rm -rf "$TMP_BASE"' EXIT

if [[ ! -x "$HOOK_SRC" ]]; then
    echo "FAIL: expected executable hook at $HOOK_SRC" >&2
    exit 1
fi

REMOTE="$TMP_BASE/remote.git"
LOCAL="$TMP_BASE/local"

git init --bare -q -b main "$REMOTE"
git clone -q "$REMOTE" "$LOCAL"
git -C "$LOCAL" config user.email "test@example.com"
git -C "$LOCAL" config user.name "Test User"
git -C "$LOCAL" checkout -q -b main
cp "$HOOK_SRC" "$LOCAL/.git/hooks/pre-push"
chmod +x "$LOCAL/.git/hooks/pre-push"

expect_push_fail() {
    local branch="$1"
    local desc="$2"
    local expected_msg="$3"
    local out
    if out=$(git -C "$LOCAL" push -u origin "$branch" 2>&1); then
        echo "FAIL ($desc): expected push to '$branch' to be blocked, but it succeeded" >&2
        exit 1
    fi
    if [[ -n "$expected_msg" && "$out" != *"$expected_msg"* ]]; then
        echo "FAIL ($desc): expected output to contain '$expected_msg', got: $out" >&2
        exit 1
    fi
}

expect_push_ok() {
    local branch="$1"
    local desc="$2"
    if ! git -C "$LOCAL" push -u origin "$branch" >/dev/null 2>&1; then
        echo "FAIL ($desc): expected push to '$branch' to succeed, but it failed" >&2
        git -C "$LOCAL" push -u origin "$branch" || true
        exit 1
    fi
}

echo "Case 1: Missing version.txt blocks push to main"
echo "hello" > "$LOCAL/README.md"
git -C "$LOCAL" add README.md
git -C "$LOCAL" commit -q -m "initial without version.txt"
expect_push_fail "main" "missing version.txt" "missing"

echo "Case 2: version.txt present without any v{semver} tag blocks push to main"
printf "0.1.0\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "add version.txt"
expect_push_fail "main" "no semver tag" "no 'v{semver}' tag"

echo "Case 3: version.txt matching v0.1.0 tag on main succeeds"
git -C "$LOCAL" tag v0.1.0
expect_push_ok "main" "matching v0.1.0"

echo "Case 4: Non-semver tags on main are ignored; mismatched v0.2.0 blocks push"
git -C "$LOCAL" tag v99.99
git -C "$LOCAL" tag release-9.9.9
expect_push_ok "main" "non-semver tags ignored"
echo "more" >> "$LOCAL/README.md"
git -C "$LOCAL" add README.md
git -C "$LOCAL" commit -q -m "bump tag only"
git -C "$LOCAL" tag v0.2.0
expect_push_fail "main" "mismatched v0.2.0" "expected '0.2.0'"

echo "Case 5: SemVer numeric ordering (0.10.0 > 0.2.0) and pre-release precedence"
printf "0.2.0\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "set 0.2.0"
git -C "$LOCAL" tag v0.10.0
expect_push_fail "main" "0.10.0 > 0.2.0" "expected '0.10.0'"
printf "0.10.0\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "set 0.10.0"
expect_push_ok "main" "matching 0.10.0"

git -C "$LOCAL" tag v1.0.0-beta.2
git -C "$LOCAL" tag v1.0.0-beta.11
git -C "$LOCAL" tag v1.0.0-rc.1
printf "1.0.0-beta.11\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "try beta.11 when rc.1 exists"
expect_push_fail "main" "rc.1 > beta.11" "expected '1.0.0-rc.1'"

printf "1.0.0-rc.1\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "set 1.0.0-rc.1"
expect_push_ok "main" "matching 1.0.0-rc.1"

git -C "$LOCAL" tag v1.0.0
echo "prep 1.0.0" >> "$LOCAL/README.md"
git -C "$LOCAL" add README.md
git -C "$LOCAL" commit -q -m "commit without updating version.txt for 1.0.0"
expect_push_fail "main" "release 1.0.0 > 1.0.0-rc.1" "expected '1.0.0'"
printf "1.0.0\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "set 1.0.0"
expect_push_ok "main" "matching 1.0.0"

echo "Case 6: Higher tag on unmerged side branch does not block main"
git -C "$LOCAL" checkout -q -b feature/side
printf "9.9.9\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "side branch release"
git -C "$LOCAL" tag v9.9.9
git -C "$LOCAL" checkout -q main
echo "main work" >> "$LOCAL/README.md"
git -C "$LOCAL" add README.md
git -C "$LOCAL" commit -q -m "main commit"
expect_push_ok "main" "side branch tag ignored on main"

echo "Case 7: Annotated tags recognized and leading 'v' in version.txt rejected"
git -C "$LOCAL" tag -a v1.1.0 -m "Release 1.1.0"
printf "v1.1.0\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "wrong leading v in version.txt"
expect_push_fail "main" "leading v rejected" "expected '1.1.0'"
printf "1.1.0\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "fix version.txt to 1.1.0"
expect_push_ok "main" "annotated tag v1.1.0"

echo "Case 8: alpha < beta < rc < rc1 < rc2 < rc10 < bare release ordering"
git -C "$LOCAL" tag v2.0.0-alpha
git -C "$LOCAL" tag v2.0.0-beta
git -C "$LOCAL" tag v2.0.0-rc
git -C "$LOCAL" tag v2.0.0-rc1
git -C "$LOCAL" tag v2.0.0-rc2
printf "2.0.0-rc1\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "try rc1 when rc2 exists"
expect_push_fail "main" "rc2 > rc1" "expected '2.0.0-rc2'"

git -C "$LOCAL" tag v2.0.0-rc10
printf "2.0.0-rc2\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "try rc2 when rc10 exists"
expect_push_fail "main" "rc10 > rc2" "expected '2.0.0-rc10'"

printf "2.0.0-rc10\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "set 2.0.0-rc10"
expect_push_ok "main" "matching 2.0.0-rc10"

git -C "$LOCAL" tag v2.0.0
echo "prep 2.0.0" >> "$LOCAL/README.md"
git -C "$LOCAL" add README.md
git -C "$LOCAL" commit -q -m "commit without updating version.txt for 2.0.0"
expect_push_fail "main" "bare 2.0.0 > 2.0.0-rc10" "expected '2.0.0'"
printf "2.0.0\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "set 2.0.0"
expect_push_ok "main" "matching 2.0.0"

echo "Case 9: Non-main branch push is allowed even with mismatched version.txt"
git -C "$LOCAL" checkout -q -b feature/wip
printf "0.0.1\n" > "$LOCAL/version.txt"
git -C "$LOCAL" add version.txt
git -C "$LOCAL" commit -q -m "wip branch"
expect_push_ok "feature/wip" "non-main branch allowed"

echo "All pre-push hook tests passed."
