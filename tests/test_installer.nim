import std/[os, strutils, unittest]
import config, git_ops, installer, target

proc makeGitSkill(dir: string, filename = "SKILL.md", content = "# Test Skill\n") =
  createDir(dir)
  writeFile(dir / filename, content)
  doAssert runGit(@["-C", dir, "init"]).exitCode == 0
  doAssert runGit(@["-C", dir, "config", "user.email", "test@example.com"]).exitCode == 0
  doAssert runGit(@["-C", dir, "config", "user.name", "Test User"]).exitCode == 0
  doAssert runGit(@["-C", dir, "add", "."]).exitCode == 0
  doAssert runGit(@["-C", dir, "commit", "-m", "initial"]).exitCode == 0

suite "installer":
  var origHome: string
  var origSkillme: string
  var tmpRoot: string
  var tmpHome: string
  var skillmeDir: string
  var harnesses: seq[HarnessConfig]

  setup:
    origHome = getEnv("HOME")
    origSkillme = getEnv("SKILLME_DIR")
    tmpRoot = getTempDir() / ("skillme_inst_test_" & $getCurrentProcessId())
    if dirExists(tmpRoot): removeDir(tmpRoot)
    tmpHome = tmpRoot / "home"
    skillmeDir = tmpRoot / "skillme"
    createDir(tmpHome)
    createDir(skillmeDir)
    putEnv("HOME", tmpHome)
    putEnv("SKILLME_DIR", skillmeDir)
    harnesses = loadHarnesses(skillmeDir)

  teardown:
    putEnv("HOME", origHome)
    if origSkillme.len > 0:
      putEnv("SKILLME_DIR", origSkillme)
    else:
      delEnv("SKILLME_DIR")
    if dirExists(tmpRoot):
      removeDir(tmpRoot)

  test "git worktree install across multiple harnesses and idempotency":
    createDir(tmpHome / ".claude")
    createDir(tmpHome / ".codex")
    makeGitSkill(skillmeDir / "git-skill")

    let t = parseTarget("--all", harnesses)
    let res1 = executeInstall(InstallRequest(
      target: t,
      skills: @["git-skill"],
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check res1.ok
    check res1.installed.len == 2
    check fileExists(tmpHome / ".claude" / "skills" / "git-skill" / "SKILL.md")
    check fileExists(tmpHome / ".codex" / "skills" / "git-skill" / "SKILL.md")
    check fileExists(tmpHome / ".claude" / "skills" / "git-skill" / ".git")
    check fileExists(tmpHome / ".codex" / "skills" / "git-skill" / ".git")

    # Second run must be idempotent
    let res2 = executeInstall(InstallRequest(
      target: t,
      skills: @["git-skill"],
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check res2.ok
    check res2.installed.len == 0
    check res2.skipped.len == 2

  test "directory copy fallback for non-git skill and idempotency":
    createDir(tmpHome / ".claude")
    createDir(skillmeDir / "plain-skill")
    writeFile(skillmeDir / "plain-skill" / "SKILL.md", "plain\n")

    let t = parseTarget("claude", harnesses)
    let res1 = executeInstall(InstallRequest(
      target: t,
      skills: @["plain-skill"],
      alias: "my-alias",
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check res1.ok
    let dest = tmpHome / ".claude" / "skills" / "my-alias"
    check dirExists(dest)
    check not symlinkExists(dest)
    check fileExists(dest / "SKILL.md")
    check fileExists(dest / SourceMarkerFile)

    let res2 = executeInstall(InstallRequest(
      target: t,
      skills: @["plain-skill"],
      alias: "my-alias",
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check res2.ok
    check res2.installed.len == 0
    check res2.skipped.len == 1

  test "symlink install with --link and idempotency":
    createDir(tmpHome / ".claude")
    createDir(skillmeDir / "link-skill")
    writeFile(skillmeDir / "link-skill" / "SKILL.md", "link\n")

    let t = parseTarget("claude", harnesses)
    let res1 = executeInstall(InstallRequest(
      target: t,
      skills: @["link-skill"],
      useLink: true,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check res1.ok
    let dest = tmpHome / ".claude" / "skills" / "link-skill"
    check symlinkExists(dest)
    check fileExists(dest / "SKILL.md")

    let res2 = executeInstall(InstallRequest(
      target: t,
      skills: @["link-skill"],
      useLink: true,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check res2.ok
    check res2.skipped.len == 1

  test "conflict detection and atomic pre-flight on multi-skill":
    createDir(tmpHome / ".claude" / "skills")
    createDir(skillmeDir / "skill-a")
    writeFile(skillmeDir / "skill-a" / "SKILL.md", "a\n")
    createDir(skillmeDir / "skill-b")
    writeFile(skillmeDir / "skill-b" / "SKILL.md", "b\n")
    createDir(skillmeDir / "other")
    createSymlink(skillmeDir / "other", tmpHome / ".claude" / "skills" / "skill-b")

    let t = parseTarget("claude", harnesses)
    let res = executeInstall(InstallRequest(
      target: t,
      skills: @["skill-a", "skill-b"],
      useLink: true,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check not res.ok
    check res.errors.len >= 1
    # Atomic: skill-a must NOT have been installed!
    check not dirExists(tmpHome / ".claude" / "skills" / "skill-a")
    check not symlinkExists(tmpHome / ".claude" / "skills" / "skill-a")

  test "git URL clone, alias, and existing checkout collision error":
    createDir(tmpHome / ".claude")
    let upstream = tmpRoot / "upstream" / "remote-skill"
    makeGitSkill(upstream)
    let url = "file://" & upstream

    let t = parseTarget("claude", harnesses)
    let res1 = executeInstall(InstallRequest(
      target: t,
      skills: @[url],
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check res1.ok
    check dirExists(skillmeDir / "remote-skill")
    check fileExists(tmpHome / ".claude" / "skills" / "remote-skill" / "SKILL.md")

    # Second direct install via URL when dir already exists in $SKILLME_DIR must error
    let res2 = executeInstall(InstallRequest(
      target: t,
      skills: @[url],
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check not res2.ok
    check res2.errors[0].contains("already exists")

    # With alias it clones to alias name
    let res3 = executeInstall(InstallRequest(
      target: t,
      skills: @[url],
      alias: "custom-remote",
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check res3.ok
    check dirExists(skillmeDir / "custom-remote")
    check fileExists(tmpHome / ".claude" / "skills" / "custom-remote" / "SKILL.md")

  test "--new agent doc, @agent vs @agent!, and partial capability warning":
    createDir(tmpHome / ".claude")
    createDir(tmpHome / ".codex") # codex has no agent-specific skills
    createDir(skillmeDir / "review-skill")
    writeFile(skillmeDir / "review-skill" / "SKILL.md", "review\n")

    let newRes = createAgentDoc(skillmeDir, "reviewer", "# Reviewer Agent")
    check newRes.ok
    let dupRes = createAgentDoc(skillmeDir, "reviewer", "dup")
    check not dupRes.ok

    # @reviewer without ! fails because no harness has reviewer folder yet
    let tNoBang = parseTarget("@reviewer", harnesses)
    let rFail = executeInstall(InstallRequest(
      target: tNoBang,
      skills: @["review-skill"],
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check not rFail.ok

    # @reviewer! creates claude agent dir, installs reviewer.md, and warns about codex
    let tBang = parseTarget("@reviewer!", harnesses)
    let rOk = executeInstall(InstallRequest(
      target: tBang,
      skills: @["review-skill"],
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check rOk.ok
    check rOk.warnings.len == 1
    check "codex" in rOk.warnings[0]
    check fileExists(tmpHome / ".claude" / "agent" / "reviewer" / "review-skill" / "SKILL.md")
    check fileExists(tmpHome / ".claude" / "agents" / "reviewer.md")

    # Now @reviewer without ! succeeds because claude agent folder exists
    createDir(skillmeDir / "second-skill")
    writeFile(skillmeDir / "second-skill" / "SKILL.md", "second\n")
    let rExisting = executeInstall(InstallRequest(
      target: tNoBang,
      skills: @["second-skill"],
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check rExisting.ok
    check fileExists(tmpHome / ".claude" / "agent" / "reviewer" / "second-skill" / "SKILL.md")

  test "project-level installs and project agent installs":
    let proj = tmpRoot / "myproj"
    createDir(proj / ".claude")
    createDir(proj / ".agents") # antigravity-cli project config dir
    createDir(skillmeDir / "proj-skill")
    writeFile(skillmeDir / "proj-skill" / "SKILL.md", "proj\n")

    # <dirpath> installs for both claude and antigravity-cli
    let tProj = parseTarget(proj & "/", harnesses)
    let r1 = executeInstall(InstallRequest(
      target: tProj,
      skills: @["proj-skill"],
      useLink: true,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check r1.ok
    check symlinkExists(proj / ".claude" / "skills" / "proj-skill")
    check symlinkExists(proj / ".agents" / "skills" / "proj-skill")

    # <harness>:<dirpath>
    let tCodexProj = parseTarget("codex:" & proj, harnesses)
    let r2 = executeInstall(InstallRequest(
      target: tCodexProj,
      skills: @["proj-skill"],
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check r2.ok
    check fileExists(proj / ".codex" / "skills" / "proj-skill" / "SKILL.md")

    # @<agent>!:<dirpath>
    discard createAgentDoc(skillmeDir, "qa", "QA instructions")
    let tProjAgent = parseTarget("@qa!:" & proj, harnesses)
    let r3 = executeInstall(InstallRequest(
      target: tProjAgent,
      skills: @["proj-skill"],
      useLink: false,
      skillmeDir: skillmeDir,
      harnesses: harnesses,
    ))
    check r3.ok
    check r3.warnings.len == 2 # codex and antigravity-cli don't support project agent skills
    check fileExists(proj / ".claude" / "agent" / "qa" / "proj-skill" / "SKILL.md")
    check fileExists(proj / ".claude" / "agents" / "qa.md")

  test "--now and --now:<dirpath> from inventory.toml":
    createDir(tmpHome / ".claude")
    let proj = tmpRoot / "invproj"
    createDir(proj / ".pi")

    let repo1 = tmpRoot / "upstream" / "inv-one"
    let repo2 = tmpRoot / "upstream" / "inv-two"
    makeGitSkill(repo1, content = "one\n")
    makeGitSkill(repo2, content = "two\n")

    writeFile(skillmeDir / "inventory.toml", """
[skills.inv-one]
url = "file://""" & repo1 & """"

[skills.inv-two]
url = "file://""" & repo2 & """"
alias = "two-custom"
""")

    let rUser1 = executeNow(parseTarget("--now", harnesses), false, skillmeDir, harnesses)
    check rUser1.ok
    check fileExists(tmpHome / ".claude" / "skills" / "inv-one" / "SKILL.md")
    check fileExists(tmpHome / ".claude" / "skills" / "two-custom" / "SKILL.md")

    # Idempotent second --now
    let rUser2 = executeNow(parseTarget("--now", harnesses), false, skillmeDir, harnesses)
    check rUser2.ok
    check rUser2.installed.len == 0
    check rUser2.skipped.len == 2

    # Project --now:<dirpath>
    let rProj = executeNow(parseTarget("--now:" & proj, harnesses), true, skillmeDir, harnesses)
    check rProj.ok
    check symlinkExists(proj / ".pi" / "skills" / "inv-one")
    check symlinkExists(proj / ".pi" / "skills" / "two-custom")
