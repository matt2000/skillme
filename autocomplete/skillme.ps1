# PowerShell completion for skillme
# Dot-source this script in your $PROFILE to enable tab completion.

Register-ArgumentCompleter -Native -CommandName skillme -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)

    $tokens = $commandAst.CommandElements | ForEach-Object { $_.Extent.Text }
    $positional = @()
    for ($i = 1; $i -lt $tokens.Count; $i++) {
        $t = $tokens[$i]
        if ($t -eq $wordToComplete -and $i -eq ($tokens.Count - 1)) { continue }
        if ($t -eq '--link') { continue }
        $positional += $t
    }

    $flags = @('--link', '--all', '--now', '--new', '--list-harnesses', '--list-skills', '--help', '--version')

    if ($wordToComplete -like '-*') {
        $flags | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object {
            [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterName', $_)
        }
        return
    }

    if ($positional.Count -eq 0) {
        $harnesses = @()
        try {
            $harnesses = (& skillme --list-harnesses 2>$null)
        } catch {}
        if (-not $harnesses -or $harnesses.Count -eq 0) {
            $harnesses = @('claude', 'codex', 'antigravity-cli', 'agy', 'copilot', 'hermes', 'pi-agent', 'pi', 'omp')
        }
        ($harnesses + @('--all', '--now', '--new')) | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object {
            [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
        }
        return
    }

    if ($positional[0] -eq '--new' -or $positional[0] -like '--now*') {
        return
    }

    $skills = @()
    try {
        $skills = (& skillme --list-skills 2>$null)
    } catch {}

    if ($wordToComplete -match '^(.*,)([^,]*)$') {
        $prefix = $Matches[1]
        $part = $Matches[2]
        $skills | Where-Object { $_ -like "$part*" } | ForEach-Object {
            $val = "$prefix$_"
            [System.Management.Automation.CompletionResult]::new($val, $val, 'ParameterValue', $_)
        }
    } else {
        $skills | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object {
            [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
        }
    }
}
