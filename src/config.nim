## Configuration, environment resolution, and TOML loading for skillme.

import std/[os, options, strutils, tables]
import toml_parser, git_ops

const
  DefaultHarnessesToml* = staticRead("../harnesses.toml")
  BaseSkillmeVersion* = staticRead("../version.txt").strip()
  SkillmeVersion* = resolveGitVersion(BaseSkillmeVersion)

type
  HarnessConfig* = object
    name*: string
    aliases*: seq[string]
    userConfigDir*: string
    userSkillsDir*: string
    userAgentSkillsDir*: string
    userAgentFile*: string
    projectConfigDir*: string
    projectSkillsDir*: string
    projectAgentSkillsDir*: string
    projectAgentFile*: string

  InventoryEntry* = object
    name*: string
    url*: string
    alias*: string

  ConfigError* = object of CatchableError

proc resolveHomeDir*(): string =
  ## Resolves the user's home directory, honoring $HOME overrides (important for tests).
  let envHome = getEnv("HOME")
  if envHome.len > 0:
    return envHome.strip(leading = false, trailing = true, chars = {'/', '\\'})
  let stdHome = getHomeDir()
  return stdHome.strip(leading = false, trailing = true, chars = {'/', '\\'})

proc getSkillmeDir*(): string =
  ## Returns $SKILLME_DIR or defaults to $HOME/.skillme.
  let envDir = getEnv("SKILLME_DIR")
  if envDir.len > 0:
    result = envDir
  else:
    result = resolveHomeDir() / ".skillme"
  if result.len > 1:
    result = result.strip(leading = false, trailing = true, chars = {'/', '\\'})

proc expandHome*(path: string): string =
  ## Expands leading `~` or `~/` using resolveHomeDir().
  if path.len == 0:
    return ""
  if path == "~":
    return resolveHomeDir()
  if path.startsWith("~/") or path.startsWith("~\\"):
    return resolveHomeDir() / path[2 .. ^1]
  return path

proc canonicalPath*(path: string): string =
  ## Resolves symlinks and normalizes path for reliable comparisons (e.g. macOS /var vs /private/var).
  if path.len == 0:
    return ""
  try:
    result = expandFilename(path)
  except OSError:
    result = normalizedPath(absolutePath(path))
  if result.len > 1:
    result = result.strip(leading = false, trailing = true, chars = {'/', '\\'})

proc resolveAgentTemplate*(tmpl, agent: string): string =
  ## Substitutes `{agent}` in a path template.
  if tmpl.len == 0:
    return ""
  result = tmpl.replace("{agent}", agent)

proc parseHarnessesTable(content: string): seq[HarnessConfig] =
  let root = parseToml(content)
  for name, val in root.pairs:
    if val.kind != tvTable:
      continue
    let tbl = val.tableVal
    result.add(HarnessConfig(
      name: name,
      aliases: tbl.getStrSeq("aliases"),
      userConfigDir: tbl.getStr("user_config_dir"),
      userSkillsDir: tbl.getStr("user_skills_dir"),
      userAgentSkillsDir: tbl.getStr("user_agent_skills_dir"),
      userAgentFile: tbl.getStr("user_agent_file"),
      projectConfigDir: tbl.getStr("project_config_dir"),
      projectSkillsDir: tbl.getStr("project_skills_dir"),
      projectAgentSkillsDir: tbl.getStr("project_agent_skills_dir"),
      projectAgentFile: tbl.getStr("project_agent_file"),
    ))

proc loadHarnesses*(skillmeDir: string): seq[HarnessConfig] =
  ## Loads harness definitions from $SKILLME_DIR/harnesses.toml if present,
  ## otherwise uses the harnesses.toml embedded into the binary.
  let overridePath = skillmeDir / "harnesses.toml"
  let content =
    if fileExists(overridePath):
      readFile(overridePath)
    else:
      DefaultHarnessesToml
  try:
    result = parseHarnessesTable(content)
  except TomlParseError as e:
    let src = if fileExists(overridePath): overridePath else: "built-in harnesses.toml"
    raise newException(ConfigError, "Failed to parse " & src & ": " & e.msg)

proc findHarness*(harnesses: seq[HarnessConfig], nameOrAlias: string): Option[HarnessConfig] =
  let needle = nameOrAlias.toLowerAscii()
  for h in harnesses:
    if h.name.toLowerAscii() == needle:
      return some(h)
    for a in h.aliases:
      if a.toLowerAscii() == needle:
        return some(h)
  return none(HarnessConfig)

proc isUserInstalled*(h: HarnessConfig): bool =
  h.userConfigDir.len > 0 and dirExists(expandHome(h.userConfigDir))

proc isProjectInstalled*(h: HarnessConfig, projectDir: string): bool =
  h.projectConfigDir.len > 0 and dirExists(projectDir / h.projectConfigDir)

proc effectiveName*(entry: InventoryEntry): string =
  if entry.alias.len > 0: entry.alias else: entry.name

proc loadInventory*(skillmeDir: string): seq[InventoryEntry] =
  ## Loads $SKILLME_DIR/inventory.toml supporting [skills.<name>], [skills] k="v", and [[skills]].
  let invPath = skillmeDir / "inventory.toml"
  if not fileExists(invPath):
    raise newException(ConfigError, "Inventory file not found: " & invPath)
  let root =
    try:
      parseToml(readFile(invPath))
    except TomlParseError as e:
      raise newException(ConfigError, "Failed to parse " & invPath & ": " & e.msg)

  if not root.hasKey("skills"):
    return @[]

  let skillsVal = root["skills"]
  case skillsVal.kind
  of tvTable:
    for key, entryVal in skillsVal.tableVal.pairs:
      case entryVal.kind
      of tvTable:
        let tbl = entryVal.tableVal
        result.add(InventoryEntry(
          name: key,
          url: tbl.getStr("url"),
          alias: tbl.getStr("alias"),
        ))
      of tvString:
        result.add(InventoryEntry(
          name: key,
          url: entryVal.strVal,
          alias: "",
        ))
      else:
        raise newException(ConfigError, "Invalid entry for skills." & key & " in " & invPath)
  of tvArrayOfTables:
    for tbl in skillsVal.aotVal:
      let name = tbl.getStr("name")
      let url = tbl.getStr("url")
      let alias = tbl.getStr("alias")
      if name.len == 0 and url.len == 0:
        raise newException(ConfigError, "[[skills]] entry in " & invPath & " requires 'name' or 'url'")
      result.add(InventoryEntry(name: name, url: url, alias: alias))
  else:
    raise newException(ConfigError, "Invalid [skills] section in " & invPath)
