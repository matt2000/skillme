# skillme

A CLI utility for installing skills across multiple harnesses.

Installing a skill creates a git worktree from the original skill checkout, if git is available and the original is a git repo. Else, it copies the skill directory entirely. If you pass `--link`, you'll get a symlink either way, or an error if the filesystem doesn't support it.

## Why?

Ask your agent, "Why might I want to use https://github.com/matt2000/skillme ?"

If it says you shouldn't, and you think it might be wrong, please file an issue with the relevant portion of your session transcript, if you don't mind.

## Dependencies

Probably git, maybe curl.

## Supported platforms


|Linux:   |[✅]|
|Mac:     |[✅]|
|Windows: |[🫤]|

## Usage

```sh
> skillme [--link] <target> <skill> [alias] [--link]
```

$SKILLME_DIR="$HOME/.skillme/" (default)

If `skill` is the name of a folder in $SKILLME_DIR,
then the skill in that folder is installed to `target`, as `alias`, if given.

If `skill` is a git url, and a dir already exists in $SKILLME_DIR for the
alias (or repo name), then nothing happens and an error message explains why.

Otherwise, the repo is checked out to $SKILLME_DIR (using alias, if given), and
a symlink to it is created in `target`.

### Supported `target` options

Harness definitions come from `$SKILLME_DIR/harnesses.toml` if present, else
from data in the binary taken from `harnesses.toml` in this repo.

A harness is considered "installed" if it's config dir exists. E.g.,
the existence of $HOME/.claude/ means we consider 'claude' to be installed for user-level targets,
and a `.claude/` dir in a project root causes us to treat 'claude' as installed for that project path.

Supported harnesses: claude, codex, antigravity-cli (agy), copilot, hermes, pi-agent, omp.

- `<harness>`: Installs skill at the user level for the harness, e.g.,
  `$HOME/.claude/skills/`

- `<harness>@<agent>`: Installs for the given agent in the given harness, e.g.,
  `$HOME/.claude/agent/<agent>`.

- `--all`: For all installed harnesses at user level.

- `@<agent>`: For agent in all defined harness **for which that agent folder already exists**.

- `<dirpath>`: At project level for all installed harnesses in the project at `dirpath`.
  Must have at least one path separator, so use `./dirpath` or `dirpath/` if needed.

- `<harness>:<dirpath>`: Install in project for that harness only.

- `@<agent>:<dirpath>`: Install in project for that agent, **for all harnesses for which there is an existing harness folder**.

- `<harness>@<agent>:<dirpath>`: Install in project `dirpath` for given harness's agent.
  You probably shouldnt be using this mode much, or else why are you using this utility?

- `--now`: Installs all skills in $SKILLME_DIR/inventory.toml for all installed harnesses.

- `--now:<dirpath>`: ^but only for a given project dirpath.

All install operations are idempotent; if the requested symlink already exists someplace, nothing happens in that place. If another symlink with the same name exists, but it points somewhere unexpected, and error is raised, and nothing happens.

If some harness that we would otherwise install for doesn't support agent-specific skills or something else we would do, then we report that, but we do as much as we can for other harnesses.

Add a '!' following and agent name (`@<agent>!`) and we will create the agent folder for you when it doesn't exist. If your colleage asks why their agent skill isn't working, ask them, "Did you bang your agent?" Unless that would be an HR violation, or otherwise in bad taste. Then don't do that. Just enjoy the joke quietly.

If we create an agent directory, and `$SKILLME_DIR/<agent-name>.md` exists, then we will install that in any targeted harnesses.

### Create an agent.

```sh
> skillme --new <agent-name> "<text>"
```

Writes `text` to `$SKILLME_DIR/<agent-name>.md` if it doesn't already exist; else
raises an error.

Then `skillme @<agent-name>! <skill>` for each skill you want to install.

### Multiple skills.

```sh
> skillme [--link] <target> <skill1>[, <skill2>][, ...] [--link]
```
Aliases not supported here. Raises an error and does nothign if there woudl be a
conflict with an existing skill.


## Repo layout

- src/ : Source code, in Nim, because its a cool language that not enough people know about.
- autocomplete/ : autocomplete scripts for the common shells (bash, zsh, powershell?)
- dist/: Empty until you build it.
- harnesses.toml: Explained above; directory path config for all supported harnesses. Pretty simple.
- inventory.toml: Some of my favorite skills on github. install.sh will copy it to $SKILLME_DIR if you pass --skills` with no arg.
- install.sh : If you have ~/bin/ or ~/.bin/ on your $PATH, copies `dist/skillme`
  to there. Or else adds dist/ to your $PATH, if we can detect your shell and the correct rc/profile
  script to update. Also installs auto-complete, if we can. Reports if we can't. Accepts a `--skills[=<url|path>` argument for an inventory.toml to copy to $SKILLME_DIR, copied from a local or ssh `remote:path/` path or fetched with curl. If given, prompts, "Install inventory for {installed, harnesses, ...} (Y/n):"
- install.bat : Like install.sh, but for an OS that makes you want someone to hit you in the head with a bat.
- tests/: Somebody probably read these, right?
- Justfile : `just make` to build into dist. `just install` to make and run install.sh. `just -l` to learn more. `brew install just` if it doesn't work.
- .gitignore : The standard tmp files & such, plus anything under dist/.

## Development

This code (at commit `bdad4da`) was created by Antigravity CLI using the "Orchestator (Neon)" model, with the obra/superpowers skills installed, in one-shot, using the text above this section, via the following prompt:

"Read @[README.md] and implement all parts the application it describes, writing a spec, a plan, and thenexecuting that plan."

Patches welcomed. May or may not get merged. 🤷
