import std/[os, options, strutils, unittest]
import config

suite "config":
  test "loads default embedded harnesses when $SKILLME_DIR/harnesses.toml is absent":
    let tmp = getTempDir() / "skillme_test_config_" & $getCurrentProcessId()
    createDir(tmp)
    defer: removeDir(tmp)

    let harnesses = loadHarnesses(tmp)
    check harnesses.len == 7
    check findHarness(harnesses, "agy").isSome
    check findHarness(harnesses, "agy").get().name == "antigravity-cli"
    check findHarness(harnesses, "pi").get().name == "pi-agent"

  test "overrides harnesses when $SKILLME_DIR/harnesses.toml is present":
    let tmp = getTempDir() / "skillme_test_config_ovr_" & $getCurrentProcessId()
    createDir(tmp)
    defer: removeDir(tmp)

    writeFile(tmp / "harnesses.toml", """
[custom-harness]
aliases = ["ch"]
user_config_dir = "~/.custom"
user_skills_dir = "~/.custom/skills"
project_config_dir = ".custom"
project_skills_dir = ".custom/skills"
""")
    let harnesses = loadHarnesses(tmp)
    check harnesses.len == 1
    check harnesses[0].name == "custom-harness"
    check findHarness(harnesses, "ch").isSome

  test "respects HOME override in expandHome and isUserInstalled":
    let origHome = getEnv("HOME")
    let tmpHome = getTempDir() / "skillme_test_home_" & $getCurrentProcessId()
    createDir(tmpHome / ".claude")
    putEnv("HOME", tmpHome)
    defer:
      putEnv("HOME", origHome)
      removeDir(tmpHome)

    check expandHome("~/.claude") == tmpHome / ".claude"
    let harnesses = loadHarnesses(tmpHome / ".skillme")
    let claude = findHarness(harnesses, "claude").get()
    let codex = findHarness(harnesses, "codex").get()
    check isUserInstalled(claude)
    check not isUserInstalled(codex)

  test "loads inventory.toml in all 3 formats":
    let tmp = getTempDir() / "skillme_test_inv_" & $getCurrentProcessId()
    createDir(tmp)
    defer: removeDir(tmp)

    writeFile(tmp / "inventory.toml", """
[skills.a]
url = "https://example.com/a.git"
alias = "a-alias"
""")
    let inv1 = loadInventory(tmp)
    check inv1.len == 1 and inv1[0].name == "a" and inv1[0].effectiveName() == "a-alias"

    writeFile(tmp / "inventory.toml", """
[skills]
b = "https://example.com/b.git"
""")
    let inv2 = loadInventory(tmp)
    check inv2.len == 1 and inv2[0].name == "b" and inv2[0].url == "https://example.com/b.git"

    writeFile(tmp / "inventory.toml", """
[[skills]]
name = "c"
url = "https://example.com/c.git"
""")
    let inv3 = loadInventory(tmp)
    check inv3.len == 1 and inv3[0].name == "c"

  test "SkillmeVersion derives from version.txt":
    check BaseSkillmeVersion == readFile("version.txt").strip()
    check BaseSkillmeVersion.len > 0
    check SkillmeVersion.startsWith(BaseSkillmeVersion)
