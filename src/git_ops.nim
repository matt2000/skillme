## Git subprocess helpers for URL detection, cloning, and worktree management.

import std/[base64, macros, os, osproc, streams, strutils]

{.push warning[Deprecated]: off.}
import std/md5
{.pop.}

const GitOpsSourcePath = currentSourcePath()

proc canonicalPathLocal(path: string): string =
  ## Resolves symlinks and normalizes path for reliable comparisons.
  if path.len == 0:
    return ""
  try:
    result = expandFilename(path)
  except OSError:
    result = normalizedPath(absolutePath(path))
  if result.len > 1:
    result = result.strip(leading = false, trailing = true, chars = {'/', '\\'})

proc isSemverIdentChar(c: char): bool =
  c in {'0'..'9', 'A'..'Z', 'a'..'z', '-'}

proc isAllDigits(s: string): bool =
  if s.len == 0:
    return false
  for c in s:
    if c notin {'0'..'9'}:
      return false
  return true

proc isValidCorePart(part: string): bool =
  if not isAllDigits(part):
    return false
  part.len == 1 or part[0] != '0'

proc isValidDotSeparatedIdents(s: string, checkNumericLeadingZero: bool): bool =
  if s.len == 0:
    return false
  for ident in s.split('.'):
    if ident.len == 0:
      return false
    for c in ident:
      if not isSemverIdentChar(c):
        return false
    if checkNumericLeadingZero and isAllDigits(ident):
      if ident.len > 1 and ident[0] == '0':
        return false
  return true

proc isValidSemver*(s: string): bool =
  ## Validates strict SemVer 2.0.0: MAJOR.MINOR.PATCH[-PRERELEASE][+BUILD].
  if s.len == 0:
    return false
  var rest = s
  let plusIdx = rest.find('+')
  if plusIdx >= 0:
    let buildMeta = rest[plusIdx + 1 .. ^1]
    if not isValidDotSeparatedIdents(buildMeta, checkNumericLeadingZero = false):
      return false
    rest = rest[0 ..< plusIdx]

  let dashIdx = rest.find('-')
  if dashIdx >= 0:
    let preRelease = rest[dashIdx + 1 .. ^1]
    if not isValidDotSeparatedIdents(preRelease, checkNumericLeadingZero = true):
      return false
    rest = rest[0 ..< dashIdx]

  let parts = rest.split('.')
  if parts.len != 3:
    return false
  for p in parts:
    if not isValidCorePart(p):
      return false
  return true

proc isValidSemverTag*(tag: string): bool =
  ## Returns true if `tag` is of the form `v{semver}` with strict SemVer 2.0.0.
  tag.len > 1 and tag[0] == 'v' and isValidSemver(tag[1 .. ^1])

proc md5Base64Url*(data: string): string =
  ## Returns unpadded Base64URL encoding of the MD5 digest of `data`.
  let digest = toMD5(data)
  result = encode(digest, safe = true).strip(leading = false, trailing = true, chars = {'='})

proc formatGitVersion*(
  baseVersion, branch, shortHash: string,
  headTags: seq[string],
  isDirty: bool,
  diffOutput: string
): tuple[version: string, warning: string] =
  ## Formats the build version string and optional compiler warning from git state.
  let base = baseVersion.strip()
  if isDirty:
    let unique = md5Base64Url(diffOutput)
    result.version = base & "-dev-" & shortHash & "/" & unique
    result.warning = "Checkout has uncommitted changes; building dev version " & result.version
  else:
    var hasSemverTag = false
    for t in headTags:
      if isValidSemverTag(t.strip()):
        hasSemverTag = true
        break
    if branch == "main" and hasSemverTag:
      result.version = base
      result.warning = ""
    else:
      result.version = base & "-beta-" & shortHash
      result.warning = ""

macro resolveGitVersion*(baseVersion: static[string], repoDir: static[string] = ""): string =
  ## Resolves SkillmeVersion at compile time from git branch, tags, and uncommitted diff.
  let targetDir =
    if repoDir.len > 0:
      repoDir
    else:
      parentDir(parentDir(GitOpsSourcePath))

  proc gitCmd(subcmd: string): tuple[output: string, exitCode: int] =
    if targetDir.len > 0:
      gorgeEx("git -C " & quoteShell(targetDir) & " " & subcmd)
    else:
      gorgeEx("git " & subcmd)

  let hashRes = gitCmd("rev-parse --short HEAD")
  let shortHash = hashRes.output.strip()
  if hashRes.exitCode != 0 or shortHash.len == 0:
    return newLit(baseVersion.strip())

  let branchRes = gitCmd("rev-parse --abbrev-ref HEAD")
  let branch = if branchRes.exitCode == 0: branchRes.output.strip() else: ""

  let tagsRes = gitCmd("tag --points-at HEAD")
  var headTags: seq[string] = @[]
  if tagsRes.exitCode == 0:
    for line in tagsRes.output.splitLines():
      let cleaned = line.strip()
      if cleaned.len > 0:
        headTags.add(cleaned)

  let statusRes = gitCmd("status --porcelain --untracked-files=no")
  let isDirty = (statusRes.exitCode == 0 and statusRes.output.strip().len > 0)

  var diffOutput = ""
  if isDirty:
    let diffRes = gitCmd("diff --no-color HEAD")
    # gorgeEx strips one trailing newline from stdout; restore it for exact `git diff HEAD` MD5.
    if diffRes.exitCode == 0 and diffRes.output.len > 0:
      diffOutput = diffRes.output & "\n"

  let formatted = formatGitVersion(baseVersion, branch, shortHash, headTags, isDirty, diffOutput)
  if formatted.warning.len > 0:
    warning(formatted.warning)
  result = newLit(formatted.version)

proc gitAvailable*(): bool =
  findExe("git").len > 0

proc runGit*(args: seq[string], workingDir = ""): tuple[output: string, exitCode: int] =
  let gitBin = findExe("git")
  if gitBin.len == 0:
    return ("git executable not found on PATH", 127)
  let p = startProcess(
    gitBin,
    workingDir = workingDir,
    args = args,
    options = {poStdErrToStdOut},
  )
  # Drain stdout/stderr before waitForExit to avoid pipe deadlocks.
  result.output = p.outputStream.readAll()
  result.exitCode = p.waitForExit()
  p.close()

proc isGitUrl*(s: string): bool =
  ## Returns true if `s` looks like a git clone URL or SCP-style git remote.
  if s.len == 0:
    return false
  let lower = s.toLowerAscii()
  if lower.startsWith("http://") or lower.startsWith("https://") or
     lower.startsWith("ssh://") or lower.startsWith("git://") or
     lower.startsWith("file://"):
    return true
  if lower.endsWith(".git"):
    return true
  # SCP-style: user@host:path (no path separator before ':')
  let colonIdx = s.find(':')
  let atIdx = s.find('@')
  if colonIdx > 0 and atIdx >= 0 and atIdx < colonIdx and colonIdx + 1 < s.len:
    let beforeColon = s[0 ..< colonIdx]
    if '/' notin beforeColon and '\\' notin beforeColon:
      return true
  return false

proc repoNameFromUrl*(url: string): string =
  ## Extracts repository name from a git URL or SCP-style path.
  var cleaned = url.strip(leading = false, trailing = true, chars = {'/', '\\'})
  if cleaned.endsWith(".git"):
    cleaned = cleaned[0 .. ^5]
  cleaned = cleaned.strip(leading = false, trailing = true, chars = {'/', '\\'})
  let slashIdx = cleaned.rfind('/')
  let bslashIdx = cleaned.rfind('\\')
  let colonIdx = cleaned.rfind(':')
  let sepIdx = max(max(slashIdx, bslashIdx), colonIdx)
  if sepIdx >= 0 and sepIdx + 1 < cleaned.len:
    result = cleaned[sepIdx + 1 .. ^1]
  else:
    result = cleaned

proc normalizeGitUrl*(url: string): string =
  result = url.strip().strip(leading = false, trailing = true, chars = {'/', '\\'})
  if result.endsWith(".git"):
    result = result[0 .. ^5]
  result = result.strip(leading = false, trailing = true, chars = {'/', '\\'})

proc isGitRepo*(dir: string): bool =
  ## Returns true if `dir` is a git repo with a valid HEAD commit (ready for worktrees).
  if not (dirExists(dir / ".git") or fileExists(dir / ".git")):
    return false
  if not gitAvailable():
    return false
  let res = runGit(@["-C", dir, "rev-parse", "--verify", "HEAD"])
  result = (res.exitCode == 0)

proc gitClone*(url, destDir: string): tuple[ok: bool, err: string] =
  if not gitAvailable():
    return (false, "git is required to clone '" & url & "' but was not found on PATH")
  let parent = parentDir(destDir)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  let res = runGit(@["clone", "--", url, destDir])
  if res.exitCode != 0:
    return (false, "git clone failed for '" & url & "': " & res.output.strip())
  return (true, "")

proc gitWorktreeAdd*(repoDir, destDir: string): tuple[ok: bool, err: string] =
  if not gitAvailable():
    return (false, "git is not available")
  discard runGit(@["-C", repoDir, "worktree", "prune"])
  let parent = parentDir(destDir)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  let res = runGit(@["-C", repoDir, "worktree", "add", "--detach", destDir, "HEAD"])
  if res.exitCode != 0:
    return (false, "git worktree add failed for '" & repoDir & "' -> '" & destDir & "': " & res.output.strip())
  return (true, "")

proc isWorktreeOf*(destDir, repoDir: string): bool =
  ## Checks whether `destDir` is a registered git worktree of `repoDir`.
  if not fileExists(destDir / ".git"):
    return false
  if not gitAvailable():
    return false
  let res = runGit(@["-C", repoDir, "worktree", "list", "--porcelain"])
  if res.exitCode != 0:
    return false
  let targetCanon = canonicalPathLocal(destDir)
  for line in res.output.splitLines():
    if line.startsWith("worktree "):
      let wtPath = line[9 .. ^1].strip()
      if canonicalPathLocal(wtPath) == targetCanon:
        return true
  return false

proc getOriginUrl*(repoDir: string): string =
  if not gitAvailable():
    return ""
  let res = runGit(@["-C", repoDir, "config", "--get", "remote.origin.url"])
  if res.exitCode == 0:
    return res.output.strip()
  return ""
