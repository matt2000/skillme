import std/[os, osproc, strutils, unittest]

suite "cli end-to-end":
  var binPath: string
  var tmpRoot: string
  var tmpHome: string
  var skillmeDir: string

  setup:
    binPath = absolutePath("dist" / "skillme")
    doAssert fileExists(binPath), "dist/skillme must be built before running CLI tests"
    tmpRoot = getTempDir() / ("skillme_cli_test_" & $getCurrentProcessId())
    if dirExists(tmpRoot): removeDir(tmpRoot)
    tmpHome = tmpRoot / "home"
    skillmeDir = tmpRoot / "skillme"
    createDir(tmpHome / ".claude")
    createDir(tmpHome / ".gemini" / "config")
    createDir(skillmeDir / "alpha")
    writeFile(skillmeDir / "alpha" / "SKILL.md", "alpha\n")
    createDir(skillmeDir / "beta")
    writeFile(skillmeDir / "beta" / "SKILL.md", "beta\n")

  teardown:
    if dirExists(tmpRoot):
      removeDir(tmpRoot)

  proc runCli(args: seq[string]): tuple[output: string, exitCode: int] =
    putEnv("HOME", tmpHome)
    putEnv("SKILLME_DIR", skillmeDir)
    let cmd = quoteShellCommand(@[binPath] & args)
    result = execCmdEx(cmd)

  test "--help and --version":
    let h = runCli(@["--help"])
    check h.exitCode == 0
    check "skillme" in h.output
    let v = runCli(@["--version"])
    check v.exitCode == 0
    check "skillme " in v.output

  test "--list-harnesses --installed and --list-skills":
    let lh = runCli(@["--list-harnesses", "--installed"])
    check lh.exitCode == 0
    check "claude" in lh.output
    check "antigravity-cli" in lh.output
    check "codex" notin lh.output

    let ls = runCli(@["--list-skills"])
    check ls.exitCode == 0
    check "alpha" in ls.output
    check "beta" in ls.output

  test "--link placement before and after args and comma multi-skill":
    let r1 = runCli(@["--link", "agy", "alpha"])
    check r1.exitCode == 0
    check symlinkExists(tmpHome / ".gemini" / "config" / "skills" / "alpha")

    let r2 = runCli(@["claude", "alpha,", "beta", "--link"])
    check r2.exitCode == 0
    check symlinkExists(tmpHome / ".claude" / "skills" / "alpha")
    check symlinkExists(tmpHome / ".claude" / "skills" / "beta")

  test "rejects extra positional args without comma":
    let r = runCli(@["claude", "alpha", "beta", "gamma"])
    check r.exitCode != 0
    check "commas" in r.output

  test "--new creates agent markdown file":
    let r = runCli(@["--new", "builder", "You build things."])
    check r.exitCode == 0
    check fileExists(skillmeDir / "builder.md")
    check "You build things." in readFile(skillmeDir / "builder.md")
