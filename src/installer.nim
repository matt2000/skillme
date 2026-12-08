## Core installation engine for skillme: target resolution, pre-flight conflict checks,
## atomic validation, idempotent installs (symlink, git worktree, or copy), and --now/--new.

import std/[options, os, sets, strutils]
import config, git_ops, target

const
  SourceMarkerFile* = ".skillme-source"

type
  InstallRequest* = object
    target*: TargetSpec
    skills*: seq[string]
    alias*: string
    useLink*: bool
    skillmeDir*: string
    harnesses*: seq[HarnessConfig]

  PlannedTarget* = object
    harness*: HarnessConfig
    skillsDir*: string
    isAgent*: bool
    agentName*: string
    needsCreateAgentDir*: bool
    agentFilePath*: string

  DestStateKind = enum
    dsEmpty
    dsAlreadyInstalled
    dsConflict

  DestState = object
    kind: DestStateKind
    reason: string

  ResolvedSkill = object
    rawArg: string
    installName: string
    sourceDir: string ## Empty before clone if needsClone is true
    cloneUrl: string
    needsClone: bool

  InstallResult* = object
    installed*: seq[string]
    skipped*: seq[string]
    warnings*: seq[string]
    errors*: seq[string]

proc ok*(res: InstallResult): bool =
  res.errors.len == 0

proc validateInstallName(name: string): string =
  if name.len == 0 or name == "." or name == "..":
    return "Invalid skill install name '" & name & "'"
  if hasPathSeparator(name):
    return "Invalid skill install name '" & name & "': must not contain path separators"
  return ""

proc createAgentDoc*(skillmeDir, agentName, text: string): tuple[ok: bool, msg: string] =
  ## Writes $SKILLME_DIR/<agent-name>.md if it does not already exist.
  try:
    validateAgentName(agentName)
  except TargetParseError as e:
    return (false, e.msg)

  let destPath = skillmeDir / (agentName & ".md")
  if fileExists(destPath) or symlinkExists(destPath) or dirExists(destPath):
    return (false, "Agent file already exists: " & destPath)

  if not dirExists(skillmeDir):
    createDir(skillmeDir)

  let content = if text.len > 0 and not text.endsWith("\n"): text & "\n" else: text
  writeFile(destPath, content)
  return (true, "Created agent file: " & destPath)

proc resolveTargets*(target: TargetSpec, harnesses: seq[HarnessConfig]): tuple[targets: seq[PlannedTarget], warnings: seq[string], errors: seq[string]] =
  case target.kind
  of tkHarness:
    let h = findHarness(harnesses, target.harness).get()
    if h.userSkillsDir.len == 0:
      result.errors.add("Harness '" & h.name & "' has no user_skills_dir configured.")
    else:
      result.targets.add(PlannedTarget(
        harness: h,
        skillsDir: expandHome(h.userSkillsDir),
      ))

  of tkAll, tkNowUser:
    for h in harnesses:
      if isUserInstalled(h):
        if h.userSkillsDir.len == 0:
          result.warnings.add("Harness '" & h.name & "' has no user_skills_dir configured; skipping.")
        else:
          result.targets.add(PlannedTarget(
            harness: h,
            skillsDir: expandHome(h.userSkillsDir),
          ))
    if result.targets.len == 0:
      result.errors.add("No installed harnesses found at user level.")

  of tkHarnessAgent:
    let h = findHarness(harnesses, target.harness).get()
    if h.userAgentSkillsDir.len == 0:
      result.errors.add("Harness '" & h.name & "' does not support agent-specific skills.")
      return
    let dir = expandHome(resolveAgentTemplate(h.userAgentSkillsDir, target.agent))
    let agentFile = if h.userAgentFile.len > 0: expandHome(resolveAgentTemplate(h.userAgentFile, target.agent)) else: ""
    let exists = dirExists(dir)
    if not exists and not target.createAgent:
      result.errors.add("Agent folder '" & dir & "' does not exist for '" & h.name & "'. Use '" & h.name & "@" & target.agent & "!' to create it.")
      return
    result.targets.add(PlannedTarget(
      harness: h,
      skillsDir: dir,
      isAgent: true,
      agentName: target.agent,
      needsCreateAgentDir: not exists,
      agentFilePath: agentFile,
    ))

  of tkAgentAll:
    if not target.createAgent:
      for h in harnesses:
        if h.userAgentSkillsDir.len == 0:
          continue
        let dir = expandHome(resolveAgentTemplate(h.userAgentSkillsDir, target.agent))
        if dirExists(dir):
          let agentFile = if h.userAgentFile.len > 0: expandHome(resolveAgentTemplate(h.userAgentFile, target.agent)) else: ""
          result.targets.add(PlannedTarget(
            harness: h,
            skillsDir: dir,
            isAgent: true,
            agentName: target.agent,
            needsCreateAgentDir: false,
            agentFilePath: agentFile,
          ))
      if result.targets.len == 0:
        result.errors.add("No defined harness has an existing folder for agent '@" & target.agent & "'. Use '@" & target.agent & "!' to create it for installed harnesses.")
    else:
      for h in harnesses:
        if not isUserInstalled(h):
          continue
        if h.userAgentSkillsDir.len == 0:
          result.warnings.add("Harness '" & h.name & "' does not support agent-specific skills; skipping.")
          continue
        let dir = expandHome(resolveAgentTemplate(h.userAgentSkillsDir, target.agent))
        let agentFile = if h.userAgentFile.len > 0: expandHome(resolveAgentTemplate(h.userAgentFile, target.agent)) else: ""
        result.targets.add(PlannedTarget(
          harness: h,
          skillsDir: dir,
          isAgent: true,
          agentName: target.agent,
          needsCreateAgentDir: not dirExists(dir),
          agentFilePath: agentFile,
        ))
      if result.targets.len == 0:
        result.errors.add("No installed harnesses supporting agent-specific skills found for '@" & target.agent & "!'.")

  of tkProjectAll, tkNowProject:
    if not dirExists(target.projectDir):
      result.errors.add("Project directory does not exist: " & target.projectDir)
      return
    let projDir = normalizedPath(absolutePath(target.projectDir))
    for h in harnesses:
      if isProjectInstalled(h, projDir):
        if h.projectSkillsDir.len == 0:
          result.warnings.add("Harness '" & h.name & "' has no project_skills_dir configured; skipping.")
        else:
          result.targets.add(PlannedTarget(
            harness: h,
            skillsDir: projDir / h.projectSkillsDir,
          ))
    if result.targets.len == 0:
      result.errors.add("No installed harnesses found in project directory '" & target.projectDir & "'.")

  of tkProjectHarness:
    if not dirExists(target.projectDir):
      result.errors.add("Project directory does not exist: " & target.projectDir)
      return
    let projDir = normalizedPath(absolutePath(target.projectDir))
    let h = findHarness(harnesses, target.harness).get()
    if h.projectSkillsDir.len == 0:
      result.errors.add("Harness '" & h.name & "' has no project_skills_dir configured.")
    else:
      result.targets.add(PlannedTarget(
        harness: h,
        skillsDir: projDir / h.projectSkillsDir,
      ))

  of tkProjectAgentAll:
    if not dirExists(target.projectDir):
      result.errors.add("Project directory does not exist: " & target.projectDir)
      return
    let projDir = normalizedPath(absolutePath(target.projectDir))
    var anyInstalled = false
    for h in harnesses:
      if not isProjectInstalled(h, projDir):
        continue
      anyInstalled = true
      if h.projectAgentSkillsDir.len == 0:
        result.warnings.add("Harness '" & h.name & "' does not support project-level agent-specific skills; skipping.")
        continue
      let dir = projDir / resolveAgentTemplate(h.projectAgentSkillsDir, target.agent)
      let agentFile = if h.projectAgentFile.len > 0: projDir / resolveAgentTemplate(h.projectAgentFile, target.agent) else: ""
      let exists = dirExists(dir)
      if exists or target.createAgent:
        result.targets.add(PlannedTarget(
          harness: h,
          skillsDir: dir,
          isAgent: true,
          agentName: target.agent,
          needsCreateAgentDir: not exists,
          agentFilePath: agentFile,
        ))
    if result.targets.len == 0:
      if not anyInstalled:
        result.errors.add("No installed harnesses found in project directory '" & target.projectDir & "'.")
      elif not target.createAgent:
        result.errors.add("No installed harness in '" & target.projectDir & "' has an existing folder for agent '@" & target.agent & "'. Use '@" & target.agent & "!:" & target.projectDir & "' to create it.")
      else:
        result.errors.add("No installed harnesses supporting project-level agent-specific skills found in '" & target.projectDir & "'.")

  of tkProjectHarnessAgent:
    if not dirExists(target.projectDir):
      result.errors.add("Project directory does not exist: " & target.projectDir)
      return
    let projDir = normalizedPath(absolutePath(target.projectDir))
    let h = findHarness(harnesses, target.harness).get()
    if h.projectAgentSkillsDir.len == 0:
      result.errors.add("Harness '" & h.name & "' does not support project-level agent-specific skills.")
      return
    let dir = projDir / resolveAgentTemplate(h.projectAgentSkillsDir, target.agent)
    let agentFile = if h.projectAgentFile.len > 0: projDir / resolveAgentTemplate(h.projectAgentFile, target.agent) else: ""
    let exists = dirExists(dir)
    if not exists and not target.createAgent:
      result.errors.add("Agent folder '" & dir & "' does not exist. Use '" & h.name & "@" & target.agent & "!:" & target.projectDir & "' to create it.")
      return
    result.targets.add(PlannedTarget(
      harness: h,
      skillsDir: dir,
      isAgent: true,
      agentName: target.agent,
      needsCreateAgentDir: not exists,
      agentFilePath: agentFile,
    ))

proc resolveSymlinkTarget(linkPath: string): string =
  let rawTarget = expandSymlink(linkPath)
  if isAbsolute(rawTarget):
    return rawTarget
  result = parentDir(linkPath) / rawTarget

proc checkDestinationState(destPath, sourceDir: string, useLink: bool): DestState =
  ## Always inspect symlinkExists before dirExists/fileExists (broken symlinks fail dirExists).
  if symlinkExists(destPath):
    let rawTarget = expandSymlink(destPath)
    let resolved = resolveSymlinkTarget(destPath)
    if sourceDir.len > 0 and dirExists(resolved) and canonicalPath(resolved) == canonicalPath(sourceDir):
      return DestState(kind: dsAlreadyInstalled)
    return DestState(kind: dsConflict, reason: "Destination '" & destPath & "' is a symlink pointing to '" & rawTarget & "'")

  if dirExists(destPath):
    if useLink:
      return DestState(kind: dsConflict, reason: "Destination '" & destPath & "' already exists as a directory (expected symlink with --link)")
    if sourceDir.len > 0:
      if isWorktreeOf(destPath, sourceDir):
        return DestState(kind: dsAlreadyInstalled)
      let markerPath = destPath / SourceMarkerFile
      if fileExists(markerPath) and readFile(markerPath).strip() == canonicalPath(sourceDir):
        return DestState(kind: dsAlreadyInstalled)
    return DestState(kind: dsConflict, reason: "Destination '" & destPath & "' already exists and does not match source skill")

  if fileExists(destPath):
    return DestState(kind: dsConflict, reason: "Destination '" & destPath & "' already exists as a file")

  return DestState(kind: dsEmpty)

proc checkAgentFileState(agentFilePath, srcAgentMd: string, useLink: bool): DestState =
  if symlinkExists(agentFilePath):
    let rawTarget = expandSymlink(agentFilePath)
    let resolved = resolveSymlinkTarget(agentFilePath)
    if fileExists(resolved) and canonicalPath(resolved) == canonicalPath(srcAgentMd):
      return DestState(kind: dsAlreadyInstalled)
    return DestState(kind: dsConflict, reason: "Agent file destination '" & agentFilePath & "' is a symlink pointing to '" & rawTarget & "'")
  if dirExists(agentFilePath):
    return DestState(kind: dsConflict, reason: "Agent file destination '" & agentFilePath & "' already exists as a directory")
  if fileExists(agentFilePath):
    if useLink:
      return DestState(kind: dsConflict, reason: "Agent file destination '" & agentFilePath & "' already exists as a regular file (expected symlink with --link)")
    if readFile(agentFilePath) == readFile(srcAgentMd):
      return DestState(kind: dsAlreadyInstalled)
    return DestState(kind: dsConflict, reason: "Agent file destination '" & agentFilePath & "' already exists with different contents")
  return DestState(kind: dsEmpty)

proc installSkillDir(sourceDir, destPath: string, useLink: bool): tuple[methodUsed: string, err: string] =
  let parent = parentDir(destPath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)

  if useLink:
    try:
      createSymlink(canonicalPath(sourceDir), destPath)
      return ("symlink", "")
    except OSError as e:
      return ("", "Failed to create symlink '" & destPath & "' -> '" & sourceDir & "': " & e.msg)

  if gitAvailable() and isGitRepo(sourceDir):
    let wtRes = gitWorktreeAdd(sourceDir, destPath)
    if not wtRes.ok:
      return ("", wtRes.err)
    return ("worktree", "")

  try:
    copyDir(sourceDir, destPath)
    writeFile(destPath / SourceMarkerFile, canonicalPath(sourceDir) & "\n")
    return ("copy", "")
  except OSError as e:
    return ("", "Failed to copy '" & sourceDir & "' -> '" & destPath & "': " & e.msg)

proc installAgentDocIfPresent(pt: PlannedTarget, skillmeDir: string, useLink: bool, res: var InstallResult) =
  if not pt.needsCreateAgentDir or pt.agentFilePath.len == 0:
    return
  let srcAgentMd = skillmeDir / (pt.agentName & ".md")
  if not fileExists(srcAgentMd):
    return
  let st = checkAgentFileState(pt.agentFilePath, srcAgentMd, useLink)
  case st.kind
  of dsAlreadyInstalled:
    res.skipped.add("Agent doc already installed: " & pt.agentFilePath)
  of dsConflict:
    res.errors.add(st.reason)
  of dsEmpty:
    let parent = parentDir(pt.agentFilePath)
    if parent.len > 0 and not dirExists(parent):
      createDir(parent)
    try:
      if useLink:
        createSymlink(canonicalPath(srcAgentMd), pt.agentFilePath)
      else:
        copyFile(srcAgentMd, pt.agentFilePath)
      res.installed.add("Installed agent file -> " & pt.agentFilePath)
    except OSError as e:
      res.errors.add("Failed to install agent file '" & pt.agentFilePath & "': " & e.msg)

proc resolveDirectSkills(skills: seq[string], alias, skillmeDir: string): tuple[resolved: seq[ResolvedSkill], errors: seq[string]] =
  if skills.len == 0:
    result.errors.add("No skill specified.")
    return
  if alias.len > 0 and skills.len > 1:
    result.errors.add("Aliases are not supported when installing multiple skills.")
    return
  if alias.len > 0:
    let nameErr = validateInstallName(alias)
    if nameErr.len > 0:
      result.errors.add(nameErr)
      return

  var seenNames = initHashSet[string]()
  for raw in skills:
    var rs: ResolvedSkill
    rs.rawArg = raw
    if isGitUrl(raw):
      let repoName = repoNameFromUrl(raw)
      let nameErr = validateInstallName(repoName)
      if nameErr.len > 0:
        result.errors.add("Could not derive valid skill name from git URL '" & raw & "': " & nameErr)
        continue
      let installName = if alias.len > 0: alias else: repoName
      let checkoutDir = skillmeDir / installName
      if dirExists(checkoutDir) or fileExists(checkoutDir) or symlinkExists(checkoutDir):
        result.errors.add("Directory '" & checkoutDir & "' already exists in $SKILLME_DIR; cannot checkout '" & raw & "'.")
        continue
      rs.installName = installName
      rs.cloneUrl = raw
      rs.needsClone = true
      rs.sourceDir = ""
    else:
      let localDir = skillmeDir / raw
      if not dirExists(localDir):
        result.errors.add("Skill '" & raw & "' was not found as a folder in '" & skillmeDir & "' and is not a recognized git URL.")
        continue
      let installName = if alias.len > 0: alias else: raw
      let nameErr = validateInstallName(installName)
      if nameErr.len > 0:
        result.errors.add(nameErr)
        continue
      rs.installName = installName
      rs.sourceDir = localDir
      rs.needsClone = false

    if rs.installName in seenNames:
      result.errors.add("Duplicate skill install name '" & rs.installName & "' in command.")
      continue
    seenNames.incl(rs.installName)
    result.resolved.add(rs)

proc runPreflightAndInstall(
    targets: seq[PlannedTarget],
    resolvedSkills: var seq[ResolvedSkill],
    useLink: bool,
    skillmeDir: string,
    res: var InstallResult
) =
  # Pre-flight check all destinations & agent files before any mutations.
  for pt in targets:
    if pt.needsCreateAgentDir and pt.agentFilePath.len > 0:
      let srcAgentMd = skillmeDir / (pt.agentName & ".md")
      if fileExists(srcAgentMd):
        let afState = checkAgentFileState(pt.agentFilePath, srcAgentMd, useLink)
        if afState.kind == dsConflict:
          res.errors.add(afState.reason)

    for rs in resolvedSkills:
      let destPath = pt.skillsDir / rs.installName
      let state = checkDestinationState(destPath, rs.sourceDir, useLink)
      if state.kind == dsConflict:
        res.errors.add(state.reason)

  if res.errors.len > 0:
    return

  # Phase 1: Clone any git URLs into $SKILLME_DIR.
  for i in 0 ..< resolvedSkills.len:
    if resolvedSkills[i].needsClone:
      let destCheckout = skillmeDir / resolvedSkills[i].installName
      let cloneRes = gitClone(resolvedSkills[i].cloneUrl, destCheckout)
      if not cloneRes.ok:
        res.errors.add(cloneRes.err)
        return
      resolvedSkills[i].sourceDir = destCheckout
      res.installed.add("Cloned " & resolvedSkills[i].cloneUrl & " -> " & destCheckout)

  # Phase 2: Create agent dirs (and install <agent>.md) and install skills.
  for pt in targets:
    if pt.needsCreateAgentDir and not dirExists(pt.skillsDir):
      createDir(pt.skillsDir)
    installAgentDocIfPresent(pt, skillmeDir, useLink, res)
    if res.errors.len > 0:
      return
    if not dirExists(pt.skillsDir):
      createDir(pt.skillsDir)

    for rs in resolvedSkills:
      let destPath = pt.skillsDir / rs.installName
      let state = checkDestinationState(destPath, rs.sourceDir, useLink)
      case state.kind
      of dsAlreadyInstalled:
        res.skipped.add("Already installed (" & pt.harness.name & "): " & destPath)
      of dsConflict:
        res.errors.add(state.reason)
        return
      of dsEmpty:
        let inst = installSkillDir(rs.sourceDir, destPath, useLink)
        if inst.err.len > 0:
          res.errors.add(inst.err)
          return
        res.installed.add("Installed '" & rs.installName & "' (" & inst.methodUsed & ") -> " & destPath)

proc executeInstall*(req: InstallRequest): InstallResult =
  let tgtRes = resolveTargets(req.target, req.harnesses)
  result.warnings.add(tgtRes.warnings)
  if tgtRes.errors.len > 0:
    result.errors.add(tgtRes.errors)
    return

  let skillRes = resolveDirectSkills(req.skills, req.alias, req.skillmeDir)
  if skillRes.errors.len > 0:
    result.errors.add(skillRes.errors)
    return

  var resolvedSkills = skillRes.resolved
  runPreflightAndInstall(tgtRes.targets, resolvedSkills, req.useLink, req.skillmeDir, result)

proc executeNow*(target: TargetSpec, useLink: bool, skillmeDir: string, harnesses: seq[HarnessConfig]): InstallResult =
  var entries: seq[InventoryEntry]
  try:
    entries = loadInventory(skillmeDir)
  except ConfigError as e:
    result.errors.add(e.msg)
    return

  if entries.len == 0:
    result.errors.add("No skills listed in " & (skillmeDir / "inventory.toml"))
    return

  let tgtRes = resolveTargets(target, harnesses)
  result.warnings.add(tgtRes.warnings)
  if tgtRes.errors.len > 0:
    result.errors.add(tgtRes.errors)
    return

  var resolvedSkills: seq[ResolvedSkill] = @[]
  var seenNames = initHashSet[string]()
  for entry in entries:
    var baseName = entry.effectiveName()
    if baseName.len == 0 and entry.url.len > 0:
      baseName = repoNameFromUrl(entry.url)
    let nameErr = validateInstallName(baseName)
    if nameErr.len > 0:
      result.errors.add(nameErr)
      continue
    if baseName in seenNames:
      result.errors.add("Duplicate skill name '" & baseName & "' in inventory.toml.")
      continue
    seenNames.incl(baseName)

    let localDir = skillmeDir / baseName
    if dirExists(localDir):
      if entry.url.len > 0:
        if isGitRepo(localDir):
          let origin = getOriginUrl(localDir)
          if origin.len > 0 and normalizeGitUrl(origin) != normalizeGitUrl(entry.url):
            result.errors.add("Existing skill '" & localDir & "' has origin '" & origin & "', expected '" & entry.url & "'.")
            continue
        else:
          result.errors.add("Existing directory '" & localDir & "' is not a git repo matching '" & entry.url & "'.")
          continue
      resolvedSkills.add(ResolvedSkill(
        rawArg: entry.url,
        installName: baseName,
        sourceDir: localDir,
        needsClone: false,
      ))
    elif fileExists(localDir) or symlinkExists(localDir):
      result.errors.add("Path '" & localDir & "' exists and is not a directory.")
    else:
      if entry.url.len == 0:
        result.errors.add("Inventory skill '" & baseName & "' does not exist in '" & skillmeDir & "' and has no url.")
        continue
      resolvedSkills.add(ResolvedSkill(
        rawArg: entry.url,
        installName: baseName,
        sourceDir: "",
        cloneUrl: entry.url,
        needsClone: true,
      ))

  if result.errors.len > 0:
    return

  runPreflightAndInstall(tgtRes.targets, resolvedSkills, useLink, skillmeDir, result)
