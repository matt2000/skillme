#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_BASE="$(mktemp -d)"
trap 'rm -rf "$TMP_BASE"' EXIT

assert_file() {
    if [[ ! -f "$1" ]]; then
        echo "FAIL: expected file $1 to exist" >&2
        exit 1
    fi
}

assert_contains() {
    if ! grep -Fq "$2" "$1"; then
        echo "FAIL: expected '$1' to contain '$2'" >&2
        cat "$1" >&2
        exit 1
    fi
}

echo "Case 1: ~/bin on PATH -> copies dist/skillme to ~/bin/skillme"
H1="$TMP_BASE/home1"
mkdir -p "$H1/bin"
env -i HOME="$H1" PATH="$H1/bin:/usr/bin:/bin" SHELL="/bin/zsh" SKILLME_DIR="$H1/.skillme" \
    bash "$REPO_DIR/install.sh" >/dev/null
assert_file "$H1/bin/skillme"
test -x "$H1/bin/skillme"

echo "Case 2: no ~/bin on PATH with zsh -> updates ~/.zshrc and installs _skillme"
H2="$TMP_BASE/home2"
mkdir -p "$H2"
env -i HOME="$H2" PATH="/usr/bin:/bin" SHELL="/bin/zsh" SKILLME_DIR="$H2/.skillme" \
    bash "$REPO_DIR/install.sh" >/dev/null
assert_file "$H2/.zshrc"
assert_contains "$H2/.zshrc" "$REPO_DIR/dist"
assert_file "$H2/.zfunc/_skillme"

echo "Case 3 & 4: --skills=<local_inventory> prompts with installed harnesses and handles n vs Y"
H3="$TMP_BASE/home3"
mkdir -p "$H3/bin" "$H3/.claude" "$H3/.codex"

# Create local git repo for inventory skill
UPSTREAM="$TMP_BASE/upstream/demo-skill"
mkdir -p "$UPSTREAM"
echo "# Demo" > "$UPSTREAM/SKILL.md"
git -C "$UPSTREAM" init -q
git -C "$UPSTREAM" config user.email "test@example.com"
git -C "$UPSTREAM" config user.name "Test User"
git -C "$UPSTREAM" add .
git -C "$UPSTREAM" commit -q -m "init"

INV="$TMP_BASE/custom_inventory.toml"
cat > "$INV" <<EOF
[skills.demo-skill]
url = "file://$UPSTREAM"
EOF

OUT_N=$(printf 'n\n' | env -i HOME="$H3" PATH="$H3/bin:/usr/bin:/bin:/opt/homebrew/bin" SHELL="/bin/bash" SKILLME_DIR="$H3/.skillme" \
    bash "$REPO_DIR/install.sh" --skills="$INV")
assert_file "$H3/.skillme/inventory.toml"
if [[ "$OUT_N" != *"Install inventory for {claude, codex} (Y/n):"* ]]; then
    echo "FAIL: unexpected prompt output: $OUT_N" >&2
    exit 1
fi
if [[ -e "$H3/.claude/skills/demo-skill" ]]; then
    echo "FAIL: skill should not be installed when user answered n" >&2
    exit 1
fi

printf 'Y\n' | env -i HOME="$H3" PATH="$H3/bin:/usr/bin:/bin:/opt/homebrew/bin" SHELL="/bin/bash" SKILLME_DIR="$H3/.skillme" \
    bash "$REPO_DIR/install.sh" --skills="$INV" >/dev/null
assert_file "$H3/.claude/skills/demo-skill/SKILL.md"
assert_file "$H3/.codex/skills/demo-skill/SKILL.md"

echo "All install.sh tests passed."
