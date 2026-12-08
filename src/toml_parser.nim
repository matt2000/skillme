## Lightweight TOML parser implemented using the Nim standard library only.
## Supports tables (`[a]`, `[a.b]`), arrays of tables (`[[a]]`), strings,
## booleans, string arrays (single- and multi-line), and `#` comments.

import std/[strutils, tables]

type
  TomlValueKind* = enum
    tvString
    tvBool
    tvArray
    tvTable
    tvArrayOfTables

  TomlValue* = ref object
    case kind*: TomlValueKind
    of tvString:
      strVal*: string
    of tvBool:
      boolVal*: bool
    of tvArray:
      arrVal*: seq[TomlValue]
    of tvTable:
      tableVal*: TomlTable
    of tvArrayOfTables:
      aotVal*: seq[TomlTable]

  TomlTable* = ref OrderedTable[string, TomlValue]

  TomlParseError* = object of CatchableError

proc newTomlTable*(): TomlTable =
  newOrderedTable[string, TomlValue]()

proc stripComment(line: string): string =
  var inDouble = false
  var inSingle = false
  var escaped = false
  for i, c in line:
    if escaped:
      escaped = false
      continue
    if inDouble:
      if c == '\\':
        escaped = true
      elif c == '"':
        inDouble = false
    elif inSingle:
      if c == '\'':
        inSingle = false
    else:
      if c == '"':
        inDouble = true
      elif c == '\'':
        inSingle = true
      elif c == '#':
        return line[0 ..< i]
  result = line

proc parseQuotedString(s: string, lineNum: int): tuple[val: string, restIdx: int] =
  if s.len == 0:
    raise newException(TomlParseError, "Line " & $lineNum & ": expected string")
  let quoteChar = s[0]
  if quoteChar == '\'':
    var i = 1
    while i < s.len and s[i] != '\'':
      inc i
    if i >= s.len:
      raise newException(TomlParseError, "Line " & $lineNum & ": unterminated literal string")
    return (s[1 ..< i], i + 1)
  elif quoteChar == '"':
    var buf = ""
    var i = 1
    while i < s.len:
      let c = s[i]
      if c == '"':
        return (buf, i + 1)
      elif c == '\\':
        inc i
        if i >= s.len:
          raise newException(TomlParseError, "Line " & $lineNum & ": unterminated escape sequence")
        case s[i]
        of '"': buf.add('"')
        of '\\': buf.add('\\')
        of 'n': buf.add('\n')
        of 't': buf.add('\t')
        of 'r': buf.add('\r')
        of 'b': buf.add('\b')
        of 'f': buf.add('\f')
        else:
          raise newException(TomlParseError, "Line " & $lineNum & ": unsupported escape \\" & s[i])
      else:
        buf.add(c)
      inc i
    raise newException(TomlParseError, "Line " & $lineNum & ": unterminated string")
  else:
    raise newException(TomlParseError, "Line " & $lineNum & ": expected quoted string")

proc splitDottedKey(raw: string, lineNum: int): seq[string] =
  var i = 0
  let n = raw.len
  while i < n:
    while i < n and raw[i] in {' ', '\t'}:
      inc i
    if i >= n:
      break
    if raw[i] in {'"', '\''}:
      let (k, nextOffset) = parseQuotedString(raw[i .. ^1], lineNum)
      result.add(k)
      i += nextOffset
    else:
      let start = i
      while i < n and raw[i] notin {'.', ' ', '\t'}:
        if raw[i] notin {'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}:
          raise newException(TomlParseError, "Line " & $lineNum & ": invalid key character '" & raw[i] & "'")
        inc i
      let part = raw[start ..< i]
      if part.len == 0:
        raise newException(TomlParseError, "Line " & $lineNum & ": empty key segment")
      result.add(part)
    while i < n and raw[i] in {' ', '\t'}:
      inc i
    if i < n:
      if raw[i] == '.':
        inc i
        if i >= n:
          raise newException(TomlParseError, "Line " & $lineNum & ": trailing '.' in key")
      else:
        raise newException(TomlParseError, "Line " & $lineNum & ": unexpected character in key: '" & raw[i] & "'")
  if result.len == 0:
    raise newException(TomlParseError, "Line " & $lineNum & ": empty key")

proc findAssignmentEquals(line: string): int =
  var inDouble = false
  var inSingle = false
  var escaped = false
  for i, c in line:
    if escaped:
      escaped = false
      continue
    if inDouble:
      if c == '\\': escaped = true
      elif c == '"': inDouble = false
    elif inSingle:
      if c == '\'': inSingle = false
    else:
      if c == '"': inDouble = true
      elif c == '\'': inSingle = true
      elif c == '=': return i
  return -1

proc bracketsBalanced(s: string): bool =
  var depth = 0
  var inDouble = false
  var inSingle = false
  var escaped = false
  for c in s:
    if escaped:
      escaped = false
      continue
    if inDouble:
      if c == '\\': escaped = true
      elif c == '"': inDouble = false
    elif inSingle:
      if c == '\'': inSingle = false
    else:
      if c == '"': inDouble = true
      elif c == '\'': inSingle = true
      elif c == '[': inc depth
      elif c == ']': dec depth
  return depth <= 0 and not inDouble and not inSingle

proc parseArray(raw: string, lineNum: int): TomlValue =
  let trimmed = raw.strip()
  if trimmed.len < 2 or trimmed[0] != '[' or trimmed[^1] != ']':
    raise newException(TomlParseError, "Line " & $lineNum & ": malformed array")
  let inner = trimmed[1 .. ^2].strip()
  var items: seq[TomlValue] = @[]
  if inner.len == 0:
    return TomlValue(kind: tvArray, arrVal: items)

  var i = 0
  let n = inner.len
  while i < n:
    while i < n and inner[i] in {' ', '\t', '\r', '\n'}:
      inc i
    if i >= n:
      break
    if inner[i] in {'"', '\''}:
      let (s, nextOffset) = parseQuotedString(inner[i .. ^1], lineNum)
      items.add(TomlValue(kind: tvString, strVal: s))
      i += nextOffset
    elif inner[i .. ^1].startsWith("true"):
      items.add(TomlValue(kind: tvBool, boolVal: true))
      i += 4
    elif inner[i .. ^1].startsWith("false"):
      items.add(TomlValue(kind: tvBool, boolVal: false))
      i += 5
    else:
      raise newException(TomlParseError, "Line " & $lineNum & ": unsupported array element near '" & inner[i .. ^1] & "'")
    while i < n and inner[i] in {' ', '\t', '\r', '\n'}:
      inc i
    if i < n:
      if inner[i] == ',':
        inc i
      else:
        raise newException(TomlParseError, "Line " & $lineNum & ": expected ',' in array")
  return TomlValue(kind: tvArray, arrVal: items)

proc parseValue(raw: string, lineNum: int): TomlValue =
  let v = raw.strip()
  if v.len == 0:
    raise newException(TomlParseError, "Line " & $lineNum & ": missing value")
  if v[0] in {'"', '\''}:
    let (s, nextIdx) = parseQuotedString(v, lineNum)
    if v[nextIdx .. ^1].strip().len > 0:
      raise newException(TomlParseError, "Line " & $lineNum & ": trailing characters after string")
    return TomlValue(kind: tvString, strVal: s)
  elif v == "true":
    return TomlValue(kind: tvBool, boolVal: true)
  elif v == "false":
    return TomlValue(kind: tvBool, boolVal: false)
  elif v[0] == '[':
    return parseArray(v, lineNum)
  else:
    raise newException(TomlParseError, "Line " & $lineNum & ": unsupported value '" & v & "'")

proc ensureTablePath(root: TomlTable, parts: seq[string], isAot: bool, lineNum: int): TomlTable =
  var cur = root
  for idx, part in parts:
    let isLast = (idx == parts.len - 1)
    if isLast and isAot:
      if not cur.hasKey(part):
        cur[part] = TomlValue(kind: tvArrayOfTables, aotVal: @[newTomlTable()])
      elif cur[part].kind == tvArrayOfTables:
        cur[part].aotVal.add(newTomlTable())
      else:
        raise newException(TomlParseError, "Line " & $lineNum & ": key '" & part & "' is not an array of tables")
      return cur[part].aotVal[^1]
    else:
      if not cur.hasKey(part):
        cur[part] = TomlValue(kind: tvTable, tableVal: newTomlTable())
      let entry = cur[part]
      case entry.kind
      of tvTable:
        cur = cur[part].tableVal
      of tvArrayOfTables:
        if entry.aotVal.len == 0:
          raise newException(TomlParseError, "Line " & $lineNum & ": empty array of tables '" & part & "'")
        cur = cur[part].aotVal[^1]
      else:
        raise newException(TomlParseError, "Line " & $lineNum & ": '" & part & "' is already defined as a non-table")
  return cur

proc parseToml*(content: string): TomlTable =
  ## Parses a TOML string into a nested OrderedTable representation.
  result = newTomlTable()
  var currentTable = result
  let lines = content.splitLines()
  var i = 0
  while i < lines.len:
    let lineNum = i + 1
    let stripped = stripComment(lines[i]).strip()
    inc i
    if stripped.len == 0:
      continue

    if stripped.startsWith("[["):
      if not stripped.endsWith("]]"):
        raise newException(TomlParseError, "Line " & $lineNum & ": expected ']]' closing array-of-tables header")
      let header = stripped[2 .. ^3].strip()
      let parts = splitDottedKey(header, lineNum)
      currentTable = ensureTablePath(result, parts, isAot = true, lineNum)
    elif stripped.startsWith("["):
      if not stripped.endsWith("]"):
        raise newException(TomlParseError, "Line " & $lineNum & ": expected ']' closing table header")
      let header = stripped[1 .. ^2].strip()
      let parts = splitDottedKey(header, lineNum)
      currentTable = ensureTablePath(result, parts, isAot = false, lineNum)
    else:
      let eqIdx = findAssignmentEquals(stripped)
      if eqIdx < 0:
        raise newException(TomlParseError, "Line " & $lineNum & ": expected '=' in key/value assignment")
      let rawKey = stripped[0 ..< eqIdx].strip()
      var rawVal = stripped[eqIdx + 1 .. ^1].strip()
      if rawVal.startsWith("[") and not bracketsBalanced(rawVal):
        while i < lines.len and not bracketsBalanced(rawVal):
          let nextPart = stripComment(lines[i]).strip()
          inc i
          if nextPart.len > 0:
            rawVal.add(" " & nextPart)
        if not bracketsBalanced(rawVal):
          raise newException(TomlParseError, "Line " & $lineNum & ": unterminated multi-line array")

      let keyParts = splitDottedKey(rawKey, lineNum)
      var target = currentTable
      if keyParts.len > 1:
        for part in keyParts[0 .. ^2]:
          if not target.hasKey(part):
            target[part] = TomlValue(kind: tvTable, tableVal: newTomlTable())
          elif target[part].kind != tvTable:
            raise newException(TomlParseError, "Line " & $lineNum & ": '" & part & "' is not a table")
          target = target[part].tableVal
      target[keyParts[^1]] = parseValue(rawVal, lineNum)

proc getStr*(tbl: TomlTable, key: string, default = ""): string =
  if tbl.hasKey(key) and tbl[key].kind == tvString:
    return tbl[key].strVal
  return default

proc getStrSeq*(tbl: TomlTable, key: string): seq[string] =
  if tbl.hasKey(key) and tbl[key].kind == tvArray:
    for item in tbl[key].arrVal:
      if item.kind == tvString:
        result.add(item.strVal)

proc getTable*(tbl: TomlTable, key: string): TomlTable =
  if tbl.hasKey(key) and tbl[key].kind == tvTable:
    return tbl[key].tableVal
  return newTomlTable()
