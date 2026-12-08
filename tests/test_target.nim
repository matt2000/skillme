import std/unittest
import config, target

suite "target":
  let harnesses = loadHarnesses("/nonexistent-skillme-dir")

  test "parses all 10 target modes":
    let t1 = parseTarget("claude", harnesses)
    check t1.kind == tkHarness and t1.harness == "claude"

    let t1Alias = parseTarget("agy", harnesses)
    check t1Alias.kind == tkHarness and t1Alias.harness == "antigravity-cli"

    let t2 = parseTarget("claude@reviewer", harnesses)
    check t2.kind == tkHarnessAgent and t2.harness == "claude" and t2.agent == "reviewer" and not t2.createAgent

    let t2Bang = parseTarget("claude@reviewer!", harnesses)
    check t2Bang.kind == tkHarnessAgent and t2Bang.harness == "claude" and t2Bang.agent == "reviewer" and t2Bang.createAgent

    let t3 = parseTarget("--all", harnesses)
    check t3.kind == tkAll

    let t4 = parseTarget("@reviewer", harnesses)
    check t4.kind == tkAgentAll and t4.agent == "reviewer" and not t4.createAgent

    let t4Bang = parseTarget("@reviewer!", harnesses)
    check t4Bang.kind == tkAgentAll and t4Bang.agent == "reviewer" and t4Bang.createAgent

    let t5 = parseTarget("./my-proj", harnesses)
    check t5.kind == tkProjectAll and t5.projectDir == "./my-proj"

    let t5Slash = parseTarget("my-proj/", harnesses)
    check t5Slash.kind == tkProjectAll and t5Slash.projectDir == "my-proj/"

    let t6 = parseTarget("codex:./my-proj", harnesses)
    check t6.kind == tkProjectHarness and t6.harness == "codex" and t6.projectDir == "./my-proj"

    let t7 = parseTarget("@reviewer!:./my-proj", harnesses)
    check t7.kind == tkProjectAgentAll and t7.agent == "reviewer" and t7.createAgent and t7.projectDir == "./my-proj"

    let t8 = parseTarget("claude@reviewer!:./my-proj", harnesses)
    check t8.kind == tkProjectHarnessAgent and t8.harness == "claude" and t8.agent == "reviewer" and t8.createAgent and t8.projectDir == "./my-proj"

    let t9 = parseTarget("--now", harnesses)
    check t9.kind == tkNowUser

    let t10 = parseTarget("--now:./my-proj", harnesses)
    check t10.kind == tkNowProject and t10.projectDir == "./my-proj"

  test "treats Windows drive paths as project directories":
    let tWin = parseTarget("C:\\repo\\proj", harnesses)
    check tWin.kind == tkProjectAll and tWin.projectDir == "C:\\repo\\proj"

  test "rejects bare unknown directory without path separator":
    expect TargetParseError:
      discard parseTarget("myproj", harnesses)

  test "rejects invalid agent names and empty parts":
    expect TargetParseError:
      discard parseTarget("@", harnesses)
    expect TargetParseError:
      discard parseTarget("@bad/name", harnesses)
    expect TargetParseError:
      discard parseTarget("@..!", harnesses)
    expect TargetParseError:
      discard parseTarget("claude:", harnesses)
    expect TargetParseError:
      discard parseTarget("--now:", harnesses)
