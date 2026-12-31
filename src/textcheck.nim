## What has to hold for the text of a Leng file before the NIF reader of the compiler reads it.
##
## The reader ends the process on an empty file, on a position with a number that does not fit and on a literal outside
## of 64 bits, and it stops in the middle of a tree at a token it does not know, which leaves a buffer that nothing can
## read. So the start of a file is looked at before it is opened, and every tree is read here token by token before it
## is parsed. A problem is a text and the place in the file where it was found.

import std / [syncio, strutils]
import "../compiler/src/lib" / [nifreader, nifcore, stringviews, bitabs]

type
  TextProblem* = object
    what*: string        ## "" when there is none
    at*: int             ## offset in the file, -1 when it is not known

const
  MaxDepth* = 3000       ## levels of one declaration, every level takes a part of the stack in all later steps
  NoEnd* = -1            ## results of `endOfTree`
  TooDeep* = -2
  BadPosition* = -3
  Header = "(.nif27)"
  HeadLen = 65536        ## the directives in front of the module end before
  ShortHead = 512
  WordEnds* = {'(', ')', '[', ']', '{', '}', '~', '#', '\'', '"', ':', '@', ' ', '\n', '\t', '\r'}
    ## where a word of NIF ends
  PositionDigits = 5     ## of a line or a column, in base 62 that is less than 2^31
  MaxFloatLen = 64
  MaxFiles = 16000       ## file names of positions that the token buffers can count
  MaxTags = 500          ## names of nodes, a token has 9 bits for the number of one. Leng has 379.

const LongPosition = "the line or column of a position has more than " & $PositionDigits & " digits"

proc noProblem*(): TextProblem = TextProblem(what: "", at: -1)

proc problem(what: string; at: int): TextProblem = TextProblem(what: what, at: at)

proc shown*(s: string; limit = 60): string =
  ## A piece of input for a message: one line, without bytes that a terminal would obey.
  result = ""
  for ch in s:
    if result.len >= limit:
      result.add "..."
      return
    if ch >= ' ' and ch < '\x7f': result.add ch
    else: result.add '?'

proc placeOf*(text: StringView; at: int; line, col: var int) =
  ## Line and column of an offset, both from 1.
  line = 1
  col = 1
  for i in 0 ..< min(at, text.len):
    if text[i] == '\n':
      inc line
      col = 1
    else: inc col

proc readHead(file: string; limit: int; head: var string): bool =
  var f = default(File)
  if not open(f, file, fmRead): return false
  var bytes = default(array[HeadLen, char])
  var n = 0
  try: n = readBuffer(f, addr bytes[0], limit)
  except: n = -1
  close f
  head = ""
  for i in 0 ..< n: head.add bytes[i]
  result = n >= 0

proc isSpace(ch: char): bool {.inline.} = ch in {' ', '\n', '\t', '\r'}

proc headPosition(head: string; start: int; stop: var int): bool =
  ## The position behind the name of a directive, false when a number of it is too long.
  var i = start
  if head[i] == '@': inc i
  for part in 0 .. 1:
    if i < head.len and head[i] == '~': inc i
    var digits = 0
    while i < head.len and head[i] in {'0'..'9', 'A'..'Z', 'a'..'z'}:
      inc i
      inc digits
    if digits > PositionDigits: return false
    if i >= head.len or head[i] != ',': break
    inc i
  while i < head.len and head[i] notin WordEnds: inc i      # the file name
  stop = i
  result = true

const Unfinished = "a directive in front of the module has no end in the first " & $HeadLen & " bytes"

proc directiveProblem(head: string; start: int; stop: var int): string =
  ## A directive in front of the module is a name, maybe with a position and a comment, then plain words and numbers.
  ## The reader takes numbers and symbols out of some of them when it opens the file.
  result = ""
  var i = start + 1
  while i < head.len and head[i] notin WordEnds: inc i
  if i < head.len and (head[i] == '@' or head[i] == '~'):
    if not headPosition(head, i, i): return LongPosition
  if i < head.len and head[i] == '#':
    inc i
    while i < head.len and head[i] != '#': inc i
    inc i
  var digits = 0
  while i < head.len and head[i] != ')':
    let ch = head[i]
    if ch in {'0'..'9'}: inc digits
    else: digits = 0
    if digits > 18: return "a number in a directive has more than 18 digits"
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', '.', '_', '-', ' ', '\n', '\t', '\r'}:
      return "a directive in front of the module contains " & shown($ch) & ", only names and numbers can be there"
    inc i
  if i >= head.len: return Unfinished
  stop = i + 1

proc versionOf(head: string): string =
  result = ""
  var i = 1
  while i < head.len and i < 20 and head[i] notin WordEnds:
    result.add head[i]
    inc i

proc headProblem(file: string; limit: int): string =
  var head = ""
  if not readHead(file, limit, head): return "the file cannot be read"
  if head.len == 0: return "not a NIF file, it is empty. A Leng file starts with " & Header
  if not head.startsWith("(.nif"): return "not a NIF file, it does not start with " & Header
  if versionOf(head) != ".nif27":
    return "the file is " & shown(versionOf(head), 20) & ", lengi reads NIF version 27, which starts with " & Header
  result = ""
  var i = 0
  while result.len == 0:
    while i < head.len and isSpace(head[i]): inc i
    if i + 1 >= head.len or head[i] != '(' or head[i+1] != '.': return
    result = directiveProblem(head, i, i)

proc headProblem*(file: string): string =
  ## Why the file cannot be opened as a Leng file, or "". Without the name of the file.
  result = headProblem(file, ShortHead)
  if result == Unfinished: result = headProblem(file, HeadLen)

const
  Base62 = {'0'..'9', 'A'..'Z', 'a'..'z'}

proc positionEnd(text: StringView; start: int): int =
  ## The place behind the numbers of a position that begins at `start` with `@` or `~`, or `BadPosition`.
  var i = start
  if text[i] == '@': inc i
  for part in 0 .. 1:
    if i < text.len and text[i] == '~': inc i
    var digits = 0
    while i < text.len and text[i] in Base62:
      inc i
      inc digits
    if digits > PositionDigits: return BadPosition
    if part == 1 or i >= text.len or text[i] != ',': return i
    inc i
  result = i

proc isAt(text: StringView; i: int; word: string): bool =
  result = i + word.len <= text.len
  for k in 0 ..< word.len:
    if not result or text[i+k] != word[k]: return false

proc endOfTree*(text: StringView; start: int; isExported: var bool; at: var int): int =
  ## The place behind the `)` that closes the tree `start` is in, or `NoEnd`, `TooDeep` or `BadPosition` with the place
  ## of the problem in `at`. NIF escapes quotes and parentheses in names and strings, so a string or a comment ends at
  ## the next `"` or `#`.
  isExported = false
  var depth = 1
  var i = start
  while i < text.len:
    let c = text[i]
    if c > ')':
      if c == '@' or c == '~':
        let stop = positionEnd(text, i)
        if stop < 0:
          at = i
          return BadPosition
        i = stop - 1
    elif c == '(':
      inc depth
      if depth > MaxDepth:
        at = i
        return TooDeep
      if isAt(text, i + 1, "exportc"): isExported = true
    elif c == ')':
      dec depth
      if depth == 0: return i + 1
    elif c == '"' or c == '#' or c == '\'':
      inc i
      while i < text.len and text[i] != c: inc i
    inc i
  at = text.len
  result = NoEnd

proc treeProblem*(stop, at: int): TextProblem =
  case stop
  of TooDeep: problem("a declaration has more than " & $MaxDepth & " nested levels", at)
  of BadPosition: problem(LongPosition, at)
  else: problem("unexpected end of the file, a `)` is missing", at)

proc digitValue(ch: char): int =
  case ch
  of '0'..'9': ord(ch) - ord('0')
  of 'a'..'f': ord(ch) - ord('a') + 10
  of 'A'..'F': ord(ch) - ord('A') + 10
  else: 0

proc magnitude(s: StringView; negative, fits: var bool): uint64 =
  ## The value of an integer literal without its sign. `fits` is false when it needs more than 64 bits.
  result = 0'u64
  fits = true
  var i = 0
  negative = s.len > 0 and s[0] == '-'
  if negative: inc i
  var base = 10'u64
  if i + 1 < s.len and s[i] == '0':
    case s[i+1]
    of 'x': base = 16'u64
    of 'o': base = 8'u64
    of 'b': base = 2'u64
    else: discard
    if base != 10'u64: inc i, 2
  while i < s.len:
    if s[i] != '_':
      let d = uint64(digitValue(s[i]))
      if result > (high(uint64) - d) div base:
        fits = false
        return
      result = result * base + d
    inc i

proc text(s: StringView): string =
  result = ""
  for i in 0 ..< s.len: result.add s[i]

proc numberProblem(t: ExpandedToken): string =
  result = ""
  var negative, fits = false
  case t.tk
  of IntLit:
    let m = magnitude(t.data, negative, fits)
    let limit = if negative: 0x8000000000000000'u64 else: 0x7fffffffffffffff'u64
    if not fits or m > limit: result = "the integer " & shown(text(t.data)) & " does not fit into 64 bits"
  of UIntLit:
    let m = magnitude(t.data, negative, fits)
    if not fits: result = "the unsigned integer " & shown(text(t.data)) & "u does not fit into 64 bits"
    elif negative and m != 0'u64: result = "the unsigned integer " & shown(text(t.data)) & "u is negative"
    elif negative: result = "an unsigned integer cannot have a sign: " & shown(text(t.data)) & "u"
  of FloatLit:
    if t.data.len > MaxFloatLen:
      result = "the number " & shown(text(t.data), 30) & " has more than " & $MaxFloatLen & " characters"
  else: discard

proc unknownProblem(t: ExpandedToken): string =
  ## The reader gives no text for a character literal that it does not take.
  if t.data.len == 0: return "a character literal is one character or \\HH between two ' and no more"
  let s = shown(text(t.data), 30)
  if t.data[0] in {'0'..'9', '-'}: "malformed number " & s & ", NIF has 12, -3, 0x1F, 5u, 1.5 and 1.5E3"
  else: "the character " & s & " cannot start a token"

proc endsInDot*(s: StringView): bool =
  ## An escaped dot as the last character of a symbol. The pool takes the last dot for the one in front of the module.
  s.len >= 3 and s[s.len-3] == '\\' and s[s.len-2] == '2' and s[s.len-1] in {'E', 'e'}

type
  Origin = object
    line, col: int64

proc positionProblem(t: ExpandedToken; parents: seq[Origin]; here: var Origin): string =
  ## The reader adds the numbers of a position to those of the node around it, in 32 bits.
  result = ""
  if t.filename.len != 0: here = Origin(line: int64(t.pos.line), col: int64(t.pos.col))
  else:
    let p = parents[parents.len-1]
    here = Origin(line: p.line + int64(t.pos.line), col: p.col + int64(t.pos.col))
  let limit = int64(high(int32))
  if here.line > limit or here.line < -limit or here.col > limit or here.col < -limit:
    result = "the lines or columns of the positions add up to more than 32 bits"

proc sameView(a: StringView; b: string): bool =
  result = a.len == b.len
  for i in 0 ..< b.len:
    if not result or a[i] != b[i]: return false

proc fileCountProblem(r: var Reader; start, known: int): string =
  ## Counts the file names of the positions of a tree that names many files.
  result = ""
  var names: seq[string] = @[]
  var t = default(ExpandedToken)
  var depth = 0
  jumpTo r, start
  while true:
    next r, t
    if t.tk == ParLe: inc depth
    elif t.tk == ParRi: dec depth
    elif t.tk == EofToken or t.tk == UnknownToken: break
    if t.filename.len != 0:
      var isNew = true
      for n in names:
        if sameView(t.filename, n): isNew = false
      if isNew: names.add text(t.filename)
      if known + names.len > MaxFiles: return "the positions name more than " & $MaxFiles & " files"
    if depth <= 0: break

proc tagProblem(t: ExpandedToken; tags: TagPool): string =
  ## A file can bring a few node names that Leng does not have, the parser gives each a number.
  result = ""
  if tags.tags.len >= MaxTags and int(tags.tags.getKeyId(text(t.data))) == 0:
    result = "the file has too many node names that Leng does not have, one is " & shown(text(t.data), 30)

proc tokenProblem*(r: var Reader; start: int; seed: NifLineInfo; knownFiles: int; tags: TagPool): TextProblem =
  ## Reads the tree that begins at `start` and says what would stop `parse` in it. The reader is at `start` again
  ## when there is no problem.
  result = noProblem()
  splitSymbols r, false
  jumpTo r, start
  var parents: seq[Origin] = @[Origin(line: int64(seed.line), col: int64(seed.col))]
  var t = default(ExpandedToken)
  var depth = 0
  var files = 0
  var what = ""
  while true:
    let at = offset(r)
    next r, t
    var here = Origin(line: 0'i64, col: 0'i64)
    case t.tk
    of EofToken: what = "unexpected end of the file, a `)` is missing"
    of UnknownToken: what = unknownProblem(t)
    of ParRi:
      dec depth
      if parents.len > 1: discard parents.pop()
    of ParLe:
      inc depth
      if t.data.len == 0: what = "a `(` without the name of a node behind it"
      elif depth > MaxDepth: what = "a declaration has more than " & $MaxDepth & " nested levels"
      else:
        what = positionProblem(t, parents, here)
        if what.len == 0: what = tagProblem(t, tags)
        parents.add here
    of IntLit, UIntLit, FloatLit: what = numberProblem(t)
    of Symbol, SymbolDef:
      if endsInDot(t.data): what = "the name " & shown(text(t.data), 30) & " ends in an escaped dot"
    else: discard
    if what.len == 0 and t.tk notin {ParLe, ParRi, EofToken, UnknownToken}: what = positionProblem(t, parents, here)
    if what.len > 0: return problem(what, at)
    if t.filename.len != 0: inc files
    if depth <= 0: break
  if knownFiles + files > MaxFiles:
    what = fileCountProblem(r, start, knownFiles)
    if what.len > 0: return problem(what, start)
  jumpTo r, start

proc tagPositionEnd*(text: StringView; start: int): int =
  ## The place behind the name and the position of the tag whose `(` is at `start`, or `BadPosition`.
  var i = start + 1
  while i < text.len and text[i] notin WordEnds: inc i
  if i < text.len and (text[i] == '@' or text[i] == '~'): result = positionEnd(text, i)
  else: result = i

proc afterDirectives*(text: StringView): int =
  ## The place of the first node that is no directive. `headProblem` has seen that they are plain.
  var i = 0
  while true:
    while i < text.len and isSpace(text[i]): inc i
    if i + 1 >= text.len or text[i] != '(' or text[i+1] != '.': return i
    while i < text.len and text[i] != ')':
      if text[i] == '#':
        inc i
        while i < text.len and text[i] != '#': inc i
      inc i
    inc i

proc restProblem*(text: StringView; start: int): TextProblem =
  ## Behind the module there are only directives, the compiler writes an index there.
  result = noProblem()
  var i = start
  while true:
    while i < text.len and isSpace(text[i]): inc i
    if i >= text.len: return
    if i + 1 >= text.len or text[i] != '(' or text[i+1] != '.':
      var piece = ""
      for k in i ..< min(i + 30, text.len): piece.add text[k]
      return problem("text behind the end of the module: " & shown(piece, 24), i)
    var isExported = false
    var at = 0
    let stop = endOfTree(text, i + 1, isExported, at)
    if stop < 0: return treeProblem(stop, at)
    i = stop
