## Target parsing and validation for all 10 skillme target modes.

import std/[options, strutils]
import config

type
  TargetKind* = enum
    tkHarness             ## <harness>
    tkHarnessAgent        ## <harness>@<agent>[!]
    tkAll                 ## --all
    tkAgentAll            ## @<agent>[!]
    tkProjectAll          ## <dirpath> (contains / or \)
    tkProjectHarness      ## <harness>:<dirpath>
    tkProjectAgentAll     ## @<agent>[!]:<dirpath>
    tkProjectHarnessAgent ## <harness>@<agent>[!]:<dirpath>
    tkNowUser             ## --now
    tkNowProject          ## --now:<dirpath>

  TargetSpec* = object
    kind*: TargetKind
    harness*: string
    agent*: string
    createAgent*: bool
    projectDir*: string

  TargetParseError* = object of CatchableError

proc hasPathSeparator*(s: string): bool =
  '/' in s or '\\' in s

proc isWindowsDrivePath*(s: string): bool =
  s.len >= 3 and s[0] in {'a'..'z', 'A'..'Z'} and s[1] == ':' and s[2] in {'/', '\\'}

proc validateAgentName*(name: string) =
  if name.len == 0:
    raise newException(TargetParseError, "Agent name cannot be empty")
  if hasPathSeparator(name) or ".." in name or '@' in name or '!' in name or ':' in name:
    raise newException(TargetParseError, "Invalid agent name '" & name & "': must not contain path separators, '..', '@', '!', or ':'")

proc parseAgentSpec(raw: string): tuple[agent: string, createAgent: bool] =
  if raw.len == 0:
    raise newException(TargetParseError, "Missing agent name after '@'")
  if raw.endsWith("!"):
    result.createAgent = true
    result.agent = raw[0 .. ^2]
  else:
    result.createAgent = false
    result.agent = raw
  validateAgentName(result.agent)

proc knownHarnessNames(harnesses: seq[HarnessConfig]): string =
  var parts: seq[string] = @[]
  for h in harnesses:
    if h.aliases.len > 0:
      parts.add(h.name & " (" & h.aliases.join(", ") & ")")
    else:
      parts.add(h.name)
  result = parts.join(", ")

proc resolveHarnessOrError(raw: string, harnesses: seq[HarnessConfig]): string =
  let found = findHarness(harnesses, raw)
  if found.isNone:
    raise newException(
      TargetParseError,
      "Unknown harness '" & raw & "'. Known harnesses: " & knownHarnessNames(harnesses) &
      ". (If '" & raw & "' is a project directory, include a path separator like './" & raw & "'.)"
    )
  result = found.get().name

proc parseTarget*(raw: string, harnesses: seq[HarnessConfig]): TargetSpec =
  ## Parses a CLI <target> string into a TargetSpec.
  if raw.len == 0:
    raise newException(TargetParseError, "Target cannot be empty")

  if raw == "--all":
    return TargetSpec(kind: tkAll)

  if raw == "--now":
    return TargetSpec(kind: tkNowUser)

  if raw.startsWith("--now:"):
    let dirpath = raw[6 .. ^1]
    if dirpath.len == 0:
      raise newException(TargetParseError, "Expected directory path after '--now:'")
    return TargetSpec(kind: tkNowProject, projectDir: dirpath)

  # @<agent>[!] or @<agent>[!]:<dirpath>
  if raw.startsWith("@"):
    let colonIdx = raw.find(':')
    if colonIdx >= 0:
      let agentRaw = raw[1 ..< colonIdx]
      let dirpath = raw[colonIdx + 1 .. ^1]
      if dirpath.len == 0:
        raise newException(TargetParseError, "Expected directory path after ':' in target '" & raw & "'")
      let (agent, createAgent) = parseAgentSpec(agentRaw)
      return TargetSpec(
        kind: tkProjectAgentAll,
        agent: agent,
        createAgent: createAgent,
        projectDir: dirpath,
      )
    else:
      let (agent, createAgent) = parseAgentSpec(raw[1 .. ^1])
      return TargetSpec(
        kind: tkAgentAll,
        agent: agent,
        createAgent: createAgent,
      )

  # <harness>[:<dirpath>] or <harness>@<agent>[!]:<dirpath>
  let colonIdx = raw.find(':')
  if colonIdx >= 0 and not isWindowsDrivePath(raw):
    let prefix = raw[0 ..< colonIdx]
    if not hasPathSeparator(prefix):
      let dirpath = raw[colonIdx + 1 .. ^1]
      if dirpath.len == 0:
        raise newException(TargetParseError, "Expected directory path after ':' in target '" & raw & "'")
      let atIdx = prefix.find('@')
      if atIdx >= 0:
        let harnessRaw = prefix[0 ..< atIdx]
        let agentRaw = prefix[atIdx + 1 .. ^1]
        if harnessRaw.len == 0:
          raise newException(TargetParseError, "Missing harness name before '@' in target '" & raw & "'")
        let harnessName = resolveHarnessOrError(harnessRaw, harnesses)
        let (agent, createAgent) = parseAgentSpec(agentRaw)
        return TargetSpec(
          kind: tkProjectHarnessAgent,
          harness: harnessName,
          agent: agent,
          createAgent: createAgent,
          projectDir: dirpath,
        )
      else:
        let harnessName = resolveHarnessOrError(prefix, harnesses)
        return TargetSpec(
          kind: tkProjectHarness,
          harness: harnessName,
          projectDir: dirpath,
        )

  # <dirpath> (must have at least one path separator)
  if hasPathSeparator(raw):
    return TargetSpec(kind: tkProjectAll, projectDir: raw)

  # <harness>@<agent>[!]
  let atIdx = raw.find('@')
  if atIdx >= 0:
    let harnessRaw = raw[0 ..< atIdx]
    let agentRaw = raw[atIdx + 1 .. ^1]
    if harnessRaw.len == 0:
      raise newException(TargetParseError, "Missing harness name before '@' in target '" & raw & "'")
    let harnessName = resolveHarnessOrError(harnessRaw, harnesses)
    let (agent, createAgent) = parseAgentSpec(agentRaw)
    return TargetSpec(
      kind: tkHarnessAgent,
      harness: harnessName,
      agent: agent,
      createAgent: createAgent,
    )

  # <harness>
  let harnessName = resolveHarnessOrError(raw, harnesses)
  return TargetSpec(kind: tkHarness, harness: harnessName)
