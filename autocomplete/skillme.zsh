#compdef skillme
# Zsh completion for skillme
# Place in a directory on $fpath (e.g., ~/.zfunc/_skillme)

_skillme_get_harnesses() {
    local -a harnesses
    if (( $+commands[skillme] )); then
        harnesses=(${(f)"$(skillme --list-harnesses 2>/dev/null)"})
    else
        harnesses=(claude codex antigravity-cli agy copilot hermes pi-agent pi omp)
    fi
    _describe -t harnesses 'harness' harnesses
}

_skillme_get_skills() {
    local -a skills
    if (( $+commands[skillme] )); then
        skills=(${(f)"$(skillme --list-skills 2>/dev/null)"})
    fi
    if (( ${#skills[@]} )); then
        _describe -t skills 'skill' skills
    fi
}

_skillme() {
    local -a pos_words
    local i
    for (( i = 2; i < CURRENT; i++ )); do
        [[ "${words[i]}" == "--link" ]] && continue
        pos_words+=("${words[i]}")
    done

    local cur="${words[CURRENT]}"

    if [[ "$cur" == -* ]]; then
        local -a opts=(
            '--link:Always create a symlink instead of git worktree or copy'
            '--all:Install for all user-level installed harnesses'
            '--now:Install all skills from $SKILLME_DIR/inventory.toml'
            '--new:Create $SKILLME_DIR/<agent-name>.md'
            '--list-harnesses:List configured harnesses'
            '--list-skills:List local skills in $SKILLME_DIR'
            '--help:Show help message'
            '--version:Show version'
        )
        _describe -t options 'skillme option' opts
        return
    fi

    if (( ${#pos_words[@]} == 0 )); then
        local -a special_targets=(
            '--all:All installed user-level harnesses'
            '--now:Install inventory.toml for all installed harnesses'
            '--new:Create a new agent markdown file'
        )
        _describe -t special 'special target' special_targets
        _skillme_get_harnesses
        _files -/
        return
    fi

    if [[ "${pos_words[1]}" == "--new" ]]; then
        return
    fi

    if [[ "${pos_words[1]}" == --now* ]]; then
        _values 'option' '--link'
        return
    fi

    if [[ "$cur" == *,* ]]; then
        local prefix="${cur%,*},"
        local part="${cur##*,}"
        local -a skills matches
        if (( $+commands[skillme] )); then
            skills=(${(f)"$(skillme --list-skills 2>/dev/null)"})
        fi
        for s in "${skills[@]}"; do
            [[ "$s" == ${part}* ]] && matches+=("${prefix}${s}")
        done
        compadd -a matches
        return
    fi

    _skillme_get_skills
}

_skillme "$@"
