# Bash completion for skillme
# Source this file or place it in ~/.local/share/bash-completion/completions/skillme

_skillme_harnesses() {
    if command -v skillme >/dev/null 2>&1; then
        skillme --list-harnesses 2>/dev/null
    else
        printf '%s\n' claude codex antigravity-cli agy copilot hermes pi-agent pi omp
    fi
}

_skillme_skills() {
    if command -v skillme >/dev/null 2>&1; then
        skillme --list-skills 2>/dev/null
    fi
}

_skillme_complete() {
    local cur prev words cword
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev="${COMP_WORDS[COMP_CWORD-1]}"

    local flags="--link --all --now --new --list-harnesses --list-skills --help --version"

    if [[ "$prev" == "--new" ]]; then
        COMPREPLY=()
        return 0
    fi

    # Count positional (non-flag) arguments before cur
    local pos=0
    local first_pos=""
    local i
    for ((i = 1; i < COMP_CWORD; i++)); do
        local w="${COMP_WORDS[i]}"
        if [[ "$w" == "--link" ]]; then
            continue
        fi
        if [[ -z "$first_pos" ]]; then
            first_pos="$w"
        fi
        ((pos++))
    done

    if [[ "$cur" == -* ]]; then
        COMPREPLY=($(compgen -W "$flags" -- "$cur"))
        return 0
    fi

    if [[ $pos -eq 0 ]]; then
        local harnesses
        harnesses=$(_skillme_harnesses)
        COMPREPLY=($(compgen -W "$harnesses --all --now --new --link" -- "$cur"))
        compopt -o default 2>/dev/null || true
        return 0
    fi

    if [[ "$first_pos" == --now* ]]; then
        COMPREPLY=($(compgen -W "--link" -- "$cur"))
        return 0
    fi

    # Completing skill name(s) (including after commas)
    local skills
    skills=$(_skillme_skills)
    if [[ "$cur" == *,* ]]; then
        local prefix="${cur%,*},"
        local part="${cur##*,}"
        local match
        COMPREPLY=()
        while IFS= read -r match; do
            COMPREPLY+=("${prefix}${match}")
        done < <(compgen -W "$skills" -- "$part")
    else
        COMPREPLY=($(compgen -W "$skills --link" -- "$cur"))
    fi
}

complete -F _skillme_complete skillme
