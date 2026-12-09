import std/[os, osproc, streams, strutils, unittest]
import git_ops

proc initTempGitRepo(baseDir: string): string =
  if dirExists(baseDir):
    removeDir(baseDir)
  createDir(baseDir)
  doAssert runGit(@["init", "-b", "main"], workingDir = baseDir).exitCode == 0
  doAssert runGit(@["config", "user.email", "test@example.com"], workingDir = baseDir).exitCode == 0
  doAssert runGit(@["config", "user.name", "Test User"], workingDir = baseDir).exitCode == 0
  writeFile(baseDir / "README.md", "hello\n")
  writeFile(baseDir / "version.txt", "1.2.3\n")
  doAssert runGit(@["add", "README.md", "version.txt"], workingDir = baseDir).exitCode == 0
  doAssert runGit(@["commit", "-m", "initial commit"], workingDir = baseDir).exitCode == 0
  result = baseDir

proc compileProbe(srcDir, tmpDir, name, repoDir: string, versionFile = "version.txt"): tuple[compileOutput: string, compileCode: int, version: string] =
  let probeFile = tmpDir / (name & ".nim")
  let binFile = tmpDir / name
  let cacheDir = tmpDir / ("nimcache_" & name)
  writeFile(probeFile,
    "import git_ops\n" &
    "const Ver = resolveGitVersion(" & escape(versionFile) & ", " & escape(repoDir) & ")\n" &
    "stdout.write(Ver)\n"
  )
  let cmd = quoteShellCommand(@[
    "nim", "c", "--hints:off", "--forceBuild",
    "--nimcache:" & cacheDir,
    "-p:" & srcDir,
    "-o:" & binFile,
    probeFile,
  ])
  let comp = execCmdEx(cmd)
  result.compileOutput = comp.output
  result.compileCode = comp.exitCode
  if comp.exitCode == 0:
    let p = startProcess(binFile, options = {poStdErrToStdOut})
    result.version = p.outputStream.readAll()
    doAssert p.waitForExit() == 0
    p.close()

suite "git_ops versioning":
  test "isValidSemver and isValidSemverTag validate strict SemVer 2.0.0":
    check isValidSemver("0.1.0")
    check isValidSemver("1.2.3")
    check isValidSemver("10.20.30")
    check isValidSemver("1.0.0-alpha")
    check isValidSemver("1.0.0-beta")
    check isValidSemver("1.0.0-rc")
    check isValidSemver("1.0.0-rc1")
    check isValidSemver("1.0.0-rc2")
    check isValidSemver("1.0.0-rc10")
    check isValidSemver("1.0.0-alpha.1")
    check isValidSemver("1.0.0-0.3.7")
    check isValidSemver("1.0.0-x.7.z.92")
    check isValidSemver("1.0.0+20130313144700")
    check isValidSemver("1.0.0-beta+exp.sha.5114f85")

    check not isValidSemver("")
    check not isValidSemver("0.1")
    check not isValidSemver("v0.1.0")
    check not isValidSemver("01.0.0")
    check not isValidSemver("0.01.0")
    check not isValidSemver("0.0.01")
    check not isValidSemver("1.0.0-01")
    check not isValidSemver("1.0.0-")
    check not isValidSemver("1.0.0+")
    check not isValidSemver("1.0.0-alpha..1")

    check isValidSemverTag("v0.1.0")
    check isValidSemverTag("v1.0.0-alpha")
    check isValidSemverTag("v1.0.0-beta")
    check isValidSemverTag("v1.0.0-rc")
    check isValidSemverTag("v1.0.0-rc1")
    check isValidSemverTag("v1.0.0-rc10")
    check isValidSemverTag("v2.3.4-rc.1+build.5")
    check not isValidSemverTag("0.1.0")
    check not isValidSemverTag("v0.1")
    check not isValidSemverTag("release-0.1.0")

  test "compareSemver, highestSemverTag, and shouldUpdateVersionFile rank pre-releases correctly":
    let ordered = @[
      "0.2.0",
      "0.10.0",
      "1.0.0-alpha",
      "1.0.0-beta",
      "1.0.0-beta.2",
      "1.0.0-beta.11",
      "1.0.0-rc",
      "1.0.0-rc1",
      "1.0.0-rc2",
      "1.0.0-rc10",
      "1.0.0",
    ]
    for i in 0 ..< ordered.len:
      check compareSemver(ordered[i], ordered[i]) == 0
      for j in (i + 1) ..< ordered.len:
        check compareSemver(ordered[i], ordered[j]) < 0
        check compareSemver(ordered[j], ordered[i]) > 0

    check compareSemver("1.0.0+build1", "1.0.0+build2") == 0
    check highestSemverTag(@["latest", "v1.0.0-rc2", "v1.0.0-rc10", "v1.0.0-beta"]) == "1.0.0-rc10"
    check highestSemverTag(@["v1.0.0-rc10", "v1.0.0"]) == "1.0.0"
    check highestSemverTag(@["latest", "release-2.0"]) == ""

    check shouldUpdateVersionFile("1.0.0-rc2", "1.0.0-rc10")
    check shouldUpdateVersionFile("1.0.0-rc10", "1.0.0")
    check not shouldUpdateVersionFile("1.0.0", "1.0.0-rc10")
    check not shouldUpdateVersionFile("1.0.0", "1.0.0")
    check not shouldUpdateVersionFile("1.0.0", "")

  test "md5Base64Url matches unpadded base64url of MD5":
    # MD5("") = d41d8cd98f00b204e9800998ecf8427e -> Base64URL without '=' = 1B2M2Y8AsgTpgAmY7PhCfg
    check md5Base64Url("") == "1B2M2Y8AsgTpgAmY7PhCfg"
    # MD5("hello") = 5d41402abc4b2a76b9719d911017c592 -> XUFAKrxLKna5cZ2REBfFkg
    check md5Base64Url("hello") == "XUFAKrxLKna5cZ2REBfFkg"
    check '=' notin md5Base64Url("hello")
    check '+' notin md5Base64Url("c\xf7>")
    check '/' notin md5Base64Url("c\xf7>")

  test "formatGitVersion covers main tagged, main untagged, feature branch, and dirty":
    let cleanTagged = formatGitVersion("0.1.0\n", "main", "abc1234", @["v0.1.0"], false, "")
    check cleanTagged.version == "0.1.0"
    check cleanTagged.warning == ""

    let mainNonSemverTag = formatGitVersion("0.1.0", "main", "abc1234", @["latest"], false, "")
    check mainNonSemverTag.version == "0.1.0-next-abc1234"
    check mainNonSemverTag.warning == ""

    let mainUntagged = formatGitVersion("0.1.0", "main", "abc1234", @[], false, "")
    check mainUntagged.version == "0.1.0-next-abc1234"
    check mainUntagged.warning == ""

    let featureTagged = formatGitVersion("0.1.0", "feature", "abc1234", @["v0.1.0"], false, "")
    check featureTagged.version == "0.1.0-next-abc1234"
    check featureTagged.warning == ""

    let dirty = formatGitVersion("0.1.0", "main", "abc1234", @["v0.1.0"], true, "diff body\n")
    check dirty.version == "0.1.0-dev-abc1234/" & md5Base64Url("diff body\n")
    check "uncommitted changes" in dirty.warning

  test "resolveGitVersion macro resolves compile-time version across git states":
    let srcDir = absolutePath("src")
    let tmpRoot = getTempDir() / ("skillme_git_ops_test_" & $getCurrentProcessId())
    if dirExists(tmpRoot): removeDir(tmpRoot)
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let repoDir = initTempGitRepo(tmpRoot / "repo")
    let shortHash = runGit(@["-C", repoDir, "rev-parse", "--short", "HEAD"]).output.strip()
    check shortHash.len > 0

    # 1. main without v{semver} tag -> -next-{hash}
    let untagged = compileProbe(srcDir, tmpRoot, "p_untagged", repoDir)
    check untagged.compileCode == 0
    check untagged.version == "1.2.3-next-" & shortHash
    check "Warning:" notin untagged.compileOutput

    # 2. main with v{semver} tag and clean checkout -> exact version, no warning
    doAssert runGit(@["-C", repoDir, "tag", "v1.2.3"]).exitCode == 0
    let tagged = compileProbe(srcDir, tmpRoot, "p_tagged", repoDir)
    check tagged.compileCode == 0
    check tagged.version == "1.2.3"
    check "Warning:" notin tagged.compileOutput

    # 3. untracked file only -> still clean
    writeFile(repoDir / "untracked.txt", "ignored\n")
    let untrackedOnly = compileProbe(srcDir, tmpRoot, "p_untracked", repoDir)
    check untrackedOnly.compileCode == 0
    check untrackedOnly.version == "1.2.3"
    check "Warning:" notin untrackedOnly.compileOutput
    removeFile(repoDir / "untracked.txt")

    # 4. non-main branch even with v{semver} tag -> -next-{hash}
    doAssert runGit(@["-C", repoDir, "checkout", "-q", "-b", "feature/test"]).exitCode == 0
    let branchProbe = compileProbe(srcDir, tmpRoot, "p_branch", repoDir)
    check branchProbe.compileCode == 0
    check branchProbe.version == "1.2.3-next-" & shortHash
    check "Warning:" notin branchProbe.compileOutput
    doAssert runGit(@["-C", repoDir, "checkout", "-q", "main"]).exitCode == 0

    # 5. uncommitted tracked modification -> warning + -dev-{hash}/{unique}
    writeFile(repoDir / "README.md", "hello\nmodified\n")
    let rawDiff = runGit(@["-C", repoDir, "diff", "--no-color", "HEAD"]).output
    let expectedUnique = md5Base64Url(rawDiff)
    let dirtyEdit = compileProbe(srcDir, tmpRoot, "p_dirty_edit", repoDir)
    check dirtyEdit.compileCode == 0
    check "uncommitted changes" in dirtyEdit.compileOutput
    check dirtyEdit.version == "1.2.3-dev-" & shortHash & "/" & expectedUnique

    # 6. staged new file -> warning + -dev-{hash}/{unique}
    writeFile(repoDir / "README.md", "hello\n")
    writeFile(repoDir / "staged.txt", "new file content\n")
    doAssert runGit(@["-C", repoDir, "add", "staged.txt"]).exitCode == 0
    let stagedDiff = runGit(@["-C", repoDir, "diff", "--no-color", "HEAD"]).output
    let expectedStagedUnique = md5Base64Url(stagedDiff)
    let dirtyStaged = compileProbe(srcDir, tmpRoot, "p_dirty_staged", repoDir)
    check dirtyStaged.compileCode == 0
    check "uncommitted changes" in dirtyStaged.compileOutput
    check dirtyStaged.version == "1.2.3-dev-" & shortHash & "/" & expectedStagedUnique
    doAssert runGit(@["-C", repoDir, "reset", "--hard", "HEAD"]).exitCode == 0
    removeFile(repoDir / "staged.txt")

    # 7. clean tagged main with pre-release tag v1.2.4-rc1 matching version.txt
    writeFile(repoDir / "version.txt", "1.2.4-rc1\n")
    doAssert runGit(@["-C", repoDir, "add", "version.txt"]).exitCode == 0
    doAssert runGit(@["-C", repoDir, "commit", "-m", "prep 1.2.4-rc1"]).exitCode == 0
    doAssert runGit(@["-C", repoDir, "tag", "v1.2.4-rc1"]).exitCode == 0
    let rcClean = compileProbe(srcDir, tmpRoot, "p_rc_clean", repoDir)
    check rcClean.compileCode == 0
    check rcClean.version == "1.2.4-rc1"
    check "Warning:" notin rcClean.compileOutput

    # 8. HEAD tag higher than version.txt writes version.txt during compile before assigning SkillmeVersion
    writeFile(repoDir / "version.txt", "1.3.0-rc2\n")
    doAssert runGit(@["-C", repoDir, "add", "version.txt"]).exitCode == 0
    doAssert runGit(@["-C", repoDir, "commit", "-m", "commit 1.3.0-rc2"]).exitCode == 0
    let bumpHash = runGit(@["-C", repoDir, "rev-parse", "--short", "HEAD"]).output.strip()
    doAssert runGit(@["-C", repoDir, "tag", "v1.3.0-rc10"]).exitCode == 0
    let bumpRc = compileProbe(srcDir, tmpRoot, "p_bump_rc", repoDir)
    check bumpRc.compileCode == 0
    check readFile(repoDir / "version.txt") == "1.3.0-rc10\n"
    let rcBumpDiff = runGit(@["-C", repoDir, "diff", "--no-color", "HEAD"]).output
    check bumpRc.version == "1.3.0-rc10-dev-" & bumpHash & "/" & md5Base64Url(rcBumpDiff)
    check "uncommitted changes" in bumpRc.compileOutput

    # Tagging bare v1.3.0 also outranks 1.3.0-rc10 and updates version.txt
    doAssert runGit(@["-C", repoDir, "tag", "v1.3.0"]).exitCode == 0
    let bumpBare = compileProbe(srcDir, tmpRoot, "p_bump_bare", repoDir)
    check bumpBare.compileCode == 0
    check readFile(repoDir / "version.txt") == "1.3.0\n"
    let bareBumpDiff = runGit(@["-C", repoDir, "diff", "--no-color", "HEAD"]).output
    check bumpBare.version == "1.3.0-dev-" & bumpHash & "/" & md5Base64Url(bareBumpDiff)

    # 9. Lower HEAD tag does not overwrite version.txt
    doAssert runGit(@["-C", repoDir, "add", "version.txt"]).exitCode == 0
    doAssert runGit(@["-C", repoDir, "commit", "-m", "commit 1.3.0"]).exitCode == 0
    doAssert runGit(@["-C", repoDir, "tag", "v1.3.0-rc1"]).exitCode == 0
    let noDowngrade = compileProbe(srcDir, tmpRoot, "p_no_downgrade", repoDir)
    check noDowngrade.compileCode == 0
    check readFile(repoDir / "version.txt") == "1.3.0\n"
    check noDowngrade.version == "1.3.0"
    check "Warning:" notin noDowngrade.compileOutput
