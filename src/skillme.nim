## CLI entrypoint for skillme.

import std/[os, strutils]
import config, target, installer

const HelpText = """
skillme - Install skills across multiple coding agent harnesses

Usage:
  skillme [--link] <target> <skill> [alias] [--link]
  skillme [--link] <target> <skill1>[, <skill2>][, ...] [--link]
  skillme [--link] --now [--link]
  skillme [--link] --now:<dirpath> [--link]
  skillme --new <agent-name> "<text>"

Options:
  --link                 Always create a symlink instead of git worktree/copy
  --now                  Install all skills from $SKILLME_DIR/inventory.toml (user level)
  --now:<dirpath>        Install all skills from $SKILLME_DIR/inventory.toml (project level)
  --new <name> "<text>"  Create $SKILLME_DIR/<name>.md with <text>
  --list-harnesses       List configured harness names (supports --installed [--project <dir>])
  --list-skills          List skill folders in $SKILLME_DIR
  -h, --help             Show this help message
  -v, --version          Show version

Targets:
  <harness>                     User level for harness (e.g., claude, agy)
  <harness>@<agent>[!]          User level for agent in harness (! creates agent dir)
  --all                         All installed harnesses at user level
  @<agent>[!]                   Agent across harnesses (! creates dir for installed harnesses)
  <dirpath>                     All installed harnesses in project (must contain / or \)
  <harness>:<dirpath>           Specific harness in project
  @<agent>[!]:<dirpath>         Agent in project harnesses (! creates agent dir)
  <harness>@<agent>[!]:<dirpath> Specific harness agent in project
"""

proc printWarningsAndErrors(res: InstallResult) =
  for w in res.warnings:
    stderr.writeLine("Warning: " & w)
  for item in res.installed:
    echo item
  for item in res.skipped:
    echo item
  for err in res.errors:
    stderr.writeLine("Error: " & err)

proc parseMultiSkills(rawArgs: seq[string]): seq[string] =
  let joined = rawArgs.join(" ")
  for part in joined.split(','):
    let cleaned = part.strip()
    if cleaned.len > 0:
      result.add(cleaned)

proc runListHarnesses(args: seq[string], skillmeDir: string, harnesses: seq[HarnessConfig]): int =
  var installedOnly = false
  var projectDir = ""
  var i = 0
  while i < args.len:
    let a = args[i]
    if a == "--list-harnesses":
      inc i
    elif a == "--installed":
      installedOnly = true
      inc i
    elif a == "--project":
      if i + 1 >= args.len:
        stderr.writeLine("Error: --project requires a directory path.")
        return 1
      projectDir = args[i + 1]
      i += 2
    else:
      stderr.writeLine("Error: Unknown option for --list-harnesses: " & a)
      return 1

  for h in harnesses:
    if installedOnly:
      if projectDir.len > 0:
        if isProjectInstalled(h, projectDir):
          echo h.name
      else:
        if isUserInstalled(h):
          echo h.name
    else:
      echo h.name
  return 0

proc runListSkills(skillmeDir: string): int =
  if not dirExists(skillmeDir):
    return 0
  for kind, path in walkDir(skillmeDir):
    if kind in {pcDir, pcLinkToDir}:
      let name = extractFilename(path)
      if not name.startsWith("."):
        echo name
  return 0

proc main(): int =
  let args = commandLineParams()
  if args.len == 0:
    stdout.write(HelpText)
    return 0

  for a in args:
    if a in ["-h", "--help"]:
      stdout.write(HelpText)
      return 0
    if a in ["-v", "--version"]:
      echo "skillme " & SkillmeVersion
      return 0

  let skillmeDir = getSkillmeDir()
  var harnesses: seq[HarnessConfig]
  try:
    harnesses = loadHarnesses(skillmeDir)
  except ConfigError as e:
    stderr.writeLine("Error: " & e.msg)
    return 1

  if "--list-harnesses" in args:
    return runListHarnesses(args, skillmeDir, harnesses)

  if "--list-skills" in args:
    return runListSkills(skillmeDir)

  if args[0] == "--new":
    if args.len != 3:
      stderr.writeLine("Error: Usage: skillme --new <agent-name> \"<text>\"")
      return 1
    let res = createAgentDoc(skillmeDir, args[1], args[2])
    if res.ok:
      echo res.msg
      return 0
    else:
      stderr.writeLine("Error: " & res.msg)
      return 1

  var useLink = false
  var positional: seq[string] = @[]
  for a in args:
    if a == "--link":
      useLink = true
    elif a == "--new":
      stderr.writeLine("Error: --new must be the first argument: skillme --new <agent-name> \"<text>\"")
      return 1
    else:
      positional.add(a)

  if positional.len == 0:
    stderr.writeLine("Error: Missing <target>.")
    return 1

  var parsedTarget: TargetSpec
  try:
    parsedTarget = parseTarget(positional[0], harnesses)
  except TargetParseError as e:
    stderr.writeLine("Error: " & e.msg)
    return 1

  if parsedTarget.kind in {tkNowUser, tkNowProject}:
    if positional.len > 1:
      stderr.writeLine("Error: '" & positional[0] & "' does not accept skill or alias arguments.")
      return 1
    let res = executeNow(parsedTarget, useLink, skillmeDir, harnesses)
    printWarningsAndErrors(res)
    return if res.ok: 0 else: 1

  if positional.len < 2:
    stderr.writeLine("Error: Missing <skill> argument for target '" & positional[0] & "'.")
    return 1

  let skillArgs = positional[1 .. ^1]
  var hasComma = false
  for s in skillArgs:
    if ',' in s:
      hasComma = true
      break

  var skills: seq[string] = @[]
  var alias = ""
  if hasComma:
    skills = parseMultiSkills(skillArgs)
    if skills.len == 0:
      stderr.writeLine("Error: No valid skills found in comma-separated list.")
      return 1
  else:
    if skillArgs.len == 1:
      skills = @[skillArgs[0]]
    elif skillArgs.len == 2:
      skills = @[skillArgs[0]]
      alias = skillArgs[1]
    else:
      stderr.writeLine("Error: Unexpected extra arguments. For multiple skills, separate them with commas: skillme <target> <skill1>, <skill2>")
      return 1

  let req = InstallRequest(
    target: parsedTarget,
    skills: skills,
    alias: alias,
    useLink: useLink,
    skillmeDir: skillmeDir,
    harnesses: harnesses,
  )
  let res = executeInstall(req)
  printWarningsAndErrors(res)
  return if res.ok: 0 else: 1

when isMainModule:
  quit(main())
