#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIST_BIN="$SCRIPT_DIR/dist/skillme"
SKILLME_DIR_RESOLVED="${SKILLME_DIR:-$HOME/.skillme}"

DO_SKILLS=0
SKILLS_ARG=""

for arg in "$@"; do
    case "$arg" in
        --skills)
            DO_SKILLS=1
            SKILLS_ARG=""
            ;;
        --skills=*)
            DO_SKILLS=1
            SKILLS_ARG="${arg#--skills=}"
            if [[ -z "$SKILLS_ARG" ]]; then
                echo "Error: --skills= requires a URL or path argument." >&2
                exit 1
            fi
            ;;
        -h|--help)
            cat <<'EOF'
Usage: ./install.sh [--skills[=<url|path>]]

Installs skillme to ~/bin or ~/.bin (if on PATH) or adds dist/ to your shell RC,
installs shell autocomplete when possible, and optionally installs an inventory.toml.
EOF
            exit 0
            ;;
        *)
            echo "Error: Unknown argument: $arg" >&2
            exit 1
            ;;
    esac
done

if [[ ! -x "$DIST_BIN" ]]; then
    echo "Error: Built binary not found at $DIST_BIN. Run 'just make' first." >&2
    exit 1
fi

path_contains_dir() {
    local target="${1%/}"
    local IFS=':'
    local entry
    for entry in $PATH; do
        entry="${entry%/}"
        if [[ "$entry" == "$target" ]]; then
            return 0
        fi
    done
    return 1
}

detect_shell_name() {
    local sh_path="${SHELL:-}"
    if [[ -z "$sh_path" ]]; then
        echo ""
    else
        basename "$sh_path"
    fi
}

detect_rc_file() {
    local sh_name="$1"
    case "$sh_name" in
        zsh)
            echo "$HOME/.zshrc"
            ;;
        bash)
            if [[ -f "$HOME/.bashrc" ]]; then
                echo "$HOME/.bashrc"
            elif [[ -f "$HOME/.bash_profile" ]]; then
                echo "$HOME/.bash_profile"
            else
                echo "$HOME/.bashrc"
            fi
            ;;
        fish)
            echo "$HOME/.config/fish/config.fish"
            ;;
        sh|dash|ksh)
            echo "$HOME/.profile"
            ;;
        *)
            echo ""
            ;;
    esac
}

INSTALLED_BIN=""
if path_contains_dir "$HOME/bin"; then
    mkdir -p "$HOME/bin"
    cp "$DIST_BIN" "$HOME/bin/skillme"
    chmod +x "$HOME/bin/skillme"
    INSTALLED_BIN="$HOME/bin/skillme"
    echo "Installed skillme to $INSTALLED_BIN"
elif path_contains_dir "$HOME/.bin"; then
    mkdir -p "$HOME/.bin"
    cp "$DIST_BIN" "$HOME/.bin/skillme"
    chmod +x "$HOME/.bin/skillme"
    INSTALLED_BIN="$HOME/.bin/skillme"
    echo "Installed skillme to $INSTALLED_BIN"
else
    INSTALLED_BIN="$DIST_BIN"
    SHELL_NAME="$(detect_shell_name)"
    RC_FILE="$(detect_rc_file "$SHELL_NAME")"
    if [[ -z "$RC_FILE" ]]; then
        echo "Warning: Could not detect your shell or rc file (\$SHELL='${SHELL:-}')."
        echo "Please add '$SCRIPT_DIR/dist' to your PATH manually."
    else
        mkdir -p "$(dirname "$RC_FILE")"
        touch "$RC_FILE"
        if grep -Fq "$SCRIPT_DIR/dist" "$RC_FILE"; then
            echo "$SCRIPT_DIR/dist is already configured in $RC_FILE"
        else
            if [[ "$SHELL_NAME" == "fish" ]]; then
                printf '\n# Added by skillme installer\nfish_add_path "%s/dist"\n' "$SCRIPT_DIR" >> "$RC_FILE"
            else
                printf '\n# Added by skillme installer\nexport PATH="%s/dist:$PATH"\n' "$SCRIPT_DIR" >> "$RC_FILE"
            fi
            echo "Added $SCRIPT_DIR/dist to PATH in $RC_FILE"
        fi
    fi
fi

# Install autocomplete
SHELL_NAME="$(detect_shell_name)"
case "$SHELL_NAME" in
    zsh)
        mkdir -p "$HOME/.zfunc"
        cp "$SCRIPT_DIR/autocomplete/skillme.zsh" "$HOME/.zfunc/_skillme"
        ZSHRC="$HOME/.zshrc"
        touch "$ZSHRC"
        if ! grep -Fq ".zfunc" "$ZSHRC"; then
            printf '\n# skillme zsh completion\nfpath=("$HOME/.zfunc" $fpath)\nautoload -Uz compinit && compinit\n' >> "$ZSHRC"
        fi
        echo "Installed zsh completion to $HOME/.zfunc/_skillme"
        ;;
    bash)
        BASH_COMP_DIR="$HOME/.local/share/bash-completion/completions"
        mkdir -p "$BASH_COMP_DIR"
        cp "$SCRIPT_DIR/autocomplete/skillme.bash" "$BASH_COMP_DIR/skillme"
        BASH_RC="$(detect_rc_file bash)"
        if [[ -n "$BASH_RC" ]]; then
            touch "$BASH_RC"
            if ! grep -Fq "autocomplete/skillme.bash" "$BASH_RC" && ! grep -Fq "bash-completion/completions/skillme" "$BASH_RC"; then
                printf '\n# skillme bash completion\n[ -f "$HOME/.local/share/bash-completion/completions/skillme" ] && source "$HOME/.local/share/bash-completion/completions/skillme"\n' >> "$BASH_RC"
            fi
        fi
        echo "Installed bash completion to $BASH_COMP_DIR/skillme"
        ;;
    *)
        echo "Note: Autocomplete not installed automatically for shell '${SHELL_NAME:-unknown}'. See '$SCRIPT_DIR/autocomplete/' for available completion scripts."
        ;;
esac

# Optional --skills[=<url|path>] inventory setup
if [[ "$DO_SKILLS" -eq 1 ]]; then
    mkdir -p "$SKILLME_DIR_RESOLVED"
    DEST_INV="$SKILLME_DIR_RESOLVED/inventory.toml"
    if [[ -z "$SKILLS_ARG" ]]; then
        cp "$SCRIPT_DIR/inventory.toml" "$DEST_INV"
        echo "Copied default inventory.toml to $DEST_INV"
    elif [[ "$SKILLS_ARG" == http://* || "$SKILLS_ARG" == https://* ]]; then
        curl -fsSL "$SKILLS_ARG" -o "$DEST_INV"
        echo "Downloaded inventory from $SKILLS_ARG to $DEST_INV"
    elif [[ -f "$SKILLS_ARG" ]]; then
        cp "$SKILLS_ARG" "$DEST_INV"
        echo "Copied inventory from $SKILLS_ARG to $DEST_INV"
    elif [[ "$SKILLS_ARG" == *:* ]]; then
        scp "$SKILLS_ARG" "$DEST_INV"
        echo "Copied inventory via scp from $SKILLS_ARG to $DEST_INV"
    else
        echo "Error: Could not resolve --skills source '$SKILLS_ARG' (not an existing file, http(s) URL, or remote:path)." >&2
        exit 1
    fi

    INSTALLED_LIST="$("$INSTALLED_BIN" --list-harnesses --installed || true)"
    if [[ -z "$INSTALLED_LIST" ]]; then
        echo "No installed harnesses detected. Run 'skillme --now' later to install skills from $DEST_INV."
    else
        HARNESS_CSV=""
        while IFS= read -r h; do
            [[ -z "$h" ]] && continue
            if [[ -z "$HARNESS_CSV" ]]; then
                HARNESS_CSV="$h"
            else
                HARNESS_CSV="$HARNESS_CSV, $h"
            fi
        done <<< "$INSTALLED_LIST"

        printf "Install inventory for {%s} (Y/n): " "$HARNESS_CSV"
        read -r REPLY || REPLY=""
        case "$REPLY" in
            ""|[yY]|[yY][eE][sS])
                "$INSTALLED_BIN" --now
                ;;
            *)
                echo "Skipped installing inventory. Run 'skillme --now' whenever you're ready."
                ;;
        esac
    fi
fi
