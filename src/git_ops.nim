## Git subprocess helpers for URL detection, cloning, and worktree management.

import std/[os, osproc, streams, strutils]
import config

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
  let targetCanon = canonicalPath(destDir)
  for line in res.output.splitLines():
    if line.startsWith("worktree "):
      let wtPath = line[9 .. ^1].strip()
      if canonicalPath(wtPath) == targetCanon:
        return true
  return false

proc getOriginUrl*(repoDir: string): string =
  if not gitAvailable():
    return ""
  let res = runGit(@["-C", repoDir, "config", "--get", "remote.origin.url"])
  if res.exitCode == 0:
    return res.output.strip()
  return ""
