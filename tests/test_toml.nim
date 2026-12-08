import std/[unittest, tables]
import toml_parser

suite "toml_parser":
  test "parses tables, nested tables, strings, booleans, and comments":
    let src = """
# Top comment
[claude]
user_config_dir = "~/.claude" # inline comment
enabled = true
note = 'literal # not a comment'
escaped = "line1\nline2\t\"quoted\""

[skills.superpowers]
url = "https://github.com/obra/superpowers.git"
"""
    let tbl = parseToml(src)
    check tbl.hasKey("claude")
    let claude = tbl.getTable("claude")
    check claude.getStr("user_config_dir") == "~/.claude"
    check claude["enabled"].boolVal == true
    check claude.getStr("note") == "literal # not a comment"
    check claude.getStr("escaped") == "line1\nline2\t\"quoted\""
    let skills = tbl.getTable("skills")
    let sp = skills.getTable("superpowers")
    check sp.getStr("url") == "https://github.com/obra/superpowers.git"

  test "parses inline and multiline arrays":
    let src = """
[pi-agent]
aliases = ["pi", "p"]
tags = [
  "one", # comment inside array
  "two",
]
empty = []
"""
    let tbl = parseToml(src)
    let pi = tbl.getTable("pi-agent")
    check pi.getStrSeq("aliases") == @["pi", "p"]
    check pi.getStrSeq("tags") == @["one", "two"]
    check pi.getStrSeq("empty").len == 0

  test "parses array of tables":
    let src = """
[[skills]]
name = "one"
url = "https://example.com/one.git"

[[skills]]
name = "two"
url = "https://example.com/two.git"
alias = "two-alias"
"""
    let tbl = parseToml(src)
    check tbl.hasKey("skills")
    check tbl["skills"].kind == tvArrayOfTables
    check tbl["skills"].aotVal.len == 2
    check tbl["skills"].aotVal[0].getStr("name") == "one"
    check tbl["skills"].aotVal[1].getStr("alias") == "two-alias"

  test "raises TomlParseError on malformed input":
    expect TomlParseError:
      discard parseToml("[unclosed")
    expect TomlParseError:
      discard parseToml("key_without_equals")
    expect TomlParseError:
      discard parseToml("a = \"unterminated")

  test "parses repository harnesses.toml and inventory.toml":
    let h = parseToml(readFile("harnesses.toml"))
    for name in ["claude", "codex", "antigravity-cli", "copilot", "hermes", "pi-agent", "omp"]:
      check h.hasKey(name)
    let inv = parseToml(readFile("inventory.toml"))
    check inv.hasKey("skills")
