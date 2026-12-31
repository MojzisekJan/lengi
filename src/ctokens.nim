## The words, numbers and texts of a C file after the C preprocessor. Every token knows its line in the original file.

import std / strutils

type
  Word* = enum
    ## The words that the parser knows. Any other word gets a higher number in `Words`.
    NoWord = "", LParen = "(", RParen = ")", LBracket = "[", RBracket = "]", LBrace = "{", RBrace = "}",
    DotW = ".", Arrow = "->", Inc = "++", Dec = "--", Amp = "&", Star = "*", Plus = "+", Minus = "-", Tilde = "~",
    Bang = "!", Slash = "/", Percent = "%", ShlW = "<<", ShrW = ">>", Less = "<", Greater = ">", LessEq = "<=",
    GreaterEq = ">=", EqEq = "==", NotEq = "!=", Caret = "^", Pipe = "|", AmpAmp = "&&", PipePipe = "||",
    Question = "?", Colon = ":", Semicolon = ";", Ellipsis = "...", Assign = "=", StarAssign = "*=",
    SlashAssign = "/=", PercentAssign = "%=", PlusAssign = "+=", MinusAssign = "-=", ShlAssign = "<<=",
    ShrAssign = ">>=", AmpAssign = "&=", CaretAssign = "^=", PipeAssign = "|=", Comma = ",", HashW = "#",
    AutoW = "auto", BreakW = "break", CaseW = "case", CharW = "char", ConstW = "const", ContinueW = "continue",
    DefaultW = "default", DoW = "do", DoubleW = "double", ElseW = "else", EnumW = "enum", ExternW = "extern",
    FloatW = "float", ForW = "for", GotoW = "goto", IfW = "if", InlineW = "inline", IntW = "int", LongW = "long",
    RegisterW = "register", RestrictW = "restrict", ReturnW = "return", ShortW = "short", SignedW = "signed",
    SizeofW = "sizeof", StaticW = "static", StructW = "struct", SwitchW = "switch", TypedefW = "typedef",
    UnionW = "union", UnsignedW = "unsigned", VoidW = "void", VolatileW = "volatile", WhileW = "while",
    AlignofW = "_Alignof", AlignasW = "_Alignas", AtomicW = "_Atomic", BoolW = "_Bool", ComplexW = "_Complex",
    GenericW = "_Generic", NoreturnW = "_Noreturn", StaticAssertW = "_Static_assert", ThreadLocalW = "_Thread_local",
    AsmW = "asm", TypeofW = "typeof", AttributeW = "__attribute__", ExtensionW = "__extension__",
    Int128W = "__int128", LabelW = "__label__", AutoTypeW = "__auto_type", LastWord = " "

  TokenKind* = enum
    EndToken, NameToken, NumberToken, CharToken, TextToken, SignToken, PackToken   ## PackToken: `#pragma pack`

  Token* = object
    kind*: TokenKind
    file*: int16          ## index in `Words.files`
    col*: int32           ## from 0
    line*: int32
    word*: int32          ## index in `Words.names`. Below `LastWord` it is a `Word`

  Words* = object
    names*: seq[string]
    meant: seq[int32]     ## for another spelling the word itself, else the same index
    slots: seq[int32]     ## a hash table of `names`, 0 or the index plus 1. Its length is a power of 2
    files*: seq[string]
    inSystem*: seq[bool]  ## of `files`: a header of the system
    tokens*: seq[Token]
    problem*: string      ## "" or what the lexer did not understand

const
  Other = {'a'..'z', 'A'..'Z', '_', '$', '\128'..'\255'}
  Digits = {'0'..'9'}
  Plain = Other + Digits      # of a name
  # other spellings of the same words
  Spellings = [("__inline", "inline"), ("__inline__", "inline"), ("__const", "const"), ("__const__", "const"),
               ("__volatile", "volatile"), ("__volatile__", "volatile"), ("__signed", "signed"),
               ("__signed__", "signed"), ("__restrict", "restrict"), ("__restrict__", "restrict"),
               # Clang puts these at the same places. The headers of macOS use them
               ("_Nullable", "restrict"), ("_Nonnull", "restrict"), ("_Null_unspecified", "restrict"),
               ("__asm", "asm"), ("__asm__", "asm"), ("__typeof", "typeof"), ("__typeof__", "typeof"),
               ("typeof_unqual", "typeof"), ("__alignof", "_Alignof"), ("__alignof__", "_Alignof"),
               ("alignof", "_Alignof"), ("alignas", "_Alignas"), ("static_assert", "_Static_assert"),
               ("__attribute", "__attribute__"), ("__thread", "_Thread_local"), ("thread_local", "_Thread_local"),
               ("__complex__", "_Complex"), ("__int128_t", "__int128"),
               ("<%", "{"), ("%>", "}"), ("<:", "["), (":>", "]")]

proc slotOf(w: Words; s: string; start, stop: int): int =
  ## Where `s[start ..< stop]` is or belongs.
  let length = stop - start
  let word = s.readRawData(start)
  var hash = 0x811c9dc5'u32
  for i in 0 ..< length: hash = (hash xor uint32(ord(word[i]))) * 0x01000193'u32
  result = int((hash xor (hash shr 15'u32)) and uint32(w.slots.len - 1))
  while w.slots[result] != 0'i32:
    let name = addr w.names[int(w.slots[result]) - 1]
    if name[].len == length:
      let known = name[].readRawData
      var i = 0
      while i < length and known[i] == word[i]: inc i
      if i == length: return
    result = (result + 1) and (w.slots.len - 1)

proc grow(w: var Words) =
  w.slots = newSeq[int32](max(2 * w.slots.len, 1024))
  for i in 0 ..< w.names.len: w.slots[slotOf(w, w.names[i], 0, w.names[i].len)] = int32(i + 1)

proc wordAt(w: var Words; s: string; start, stop: int): int32 =
  ## The number of `s[start ..< stop]`, without a copy of a known word.
  if 2 * w.names.len >= w.slots.len: grow w
  let slot = slotOf(w, s, start, stop)
  if w.slots[slot] != 0'i32: return w.meant[int(w.slots[slot]) - 1]
  result = int32(w.names.len)
  w.names.add s.substr(start, stop - 1)
  w.meant.add result
  w.slots[slot] = int32(w.names.len)

proc wordId*(w: var Words; name: string): int32 = wordAt(w, name, 0, name.len)

proc initWords*(): Words =
  result = Words(names: @[], meant: @[], slots: @[], files: @[], inSystem: @[], tokens: @[], problem: "")
  for i in 0 .. ord(LastWord): discard wordId(result, $Word(i))
  for (name, same) in items(Spellings):
    let word = wordId(result, same)
    result.meant[int(wordId(result, name))] = word

proc isWord*(t: Token; w: Word): bool {.inline.} =
  t.word == int32(ord(w)) and (t.kind == NameToken or t.kind == SignToken)

proc knownWord*(t: Token): Word =
  ## `NoWord` for a literal and for a name of the program.
  if t.kind in {NameToken, SignToken} and t.word < int32(ord(LastWord)): Word(t.word) else: NoWord

proc fileId(w: var Words; name: string; current = 0'i16): int16 =
  if int(current) < w.files.len and w.files[int(current)] == name: return current
  for i in 0 ..< w.files.len:
    if w.files[i] == name: return int16(i)
  w.files.add name
  w.inSystem.add false
  result = int16(w.files.len - 1)

type
  Lexer = object
    pos, lineStart: int
    line: int32
    file: int16
    isNim: bool        ## the lines are those of a file in Nim, one of which gives several lines in C

proc lineEnd(s: string; start: int): int =
  result = start
  while result < s.len and s[result] != '\n': inc result

proc directive(w: var Words; x: var Lexer; s: string) =
  ## A line that begins with `#`: `# 12 "file.h" 1 3` or a pragma.
  let stop = lineEnd(s, x.pos)
  var i = x.pos + 1
  while i < stop and s[i] == ' ': inc i
  if i < stop and s[i] in Digits:
    var line = 0
    while i < stop and s[i] in Digits:
      line = line * 10 + ord(s[i]) - ord('0')
      inc i
    while i < stop and s[i] != '"': inc i
    var name = ""
    inc i
    while i < stop and s[i] != '"':
      if s[i] == '\\' and i + 1 < stop: inc i
      name.add s[i]
      inc i
    x.file = fileId(w, name, x.file)
    let flags = s.substr(i + 1, stop - 1) & " "
    if flags.contains(" 3 "): w.inSystem[int(x.file)] = true
    x.line = int32(line - 1)        # the next line has this number
    x.isNim = name.endsWith(".nim")
    if x.isNim: x.line = int32(line)
  else:
    const Pack = "pragma pack"
    if i + Pack.len <= stop and s.substr(i, i + Pack.len - 1) == Pack:
      w.tokens.add Token(kind: PackToken, file: x.file, col: 0'i32, line: x.line,
                         word: wordId(w, s.substr(i + Pack.len, stop - 1)))
    for changing in ["pragma scalar_storage_order", "pragma redefine_extname"]:
      if w.problem.len == 0 and i + changing.len <= stop and s.substr(i, i + changing.len - 1) == changing:
        w.problem = "a " & changing
  x.pos = stop

proc quoted(s: string; start: int): int =
  ## The place behind the text or character that begins there.
  result = start + 1
  while result < s.len and s[result] != s[start] and s[result] != '\n':
    if s[result] == '\\': inc result
    inc result
  inc result

proc signLength(s: string; i: int): int =
  ## The longest sign at this place.
  let c = s[i]
  if c in {'(', ')', '[', ']', '{', '}', ',', ';'} or i + 1 >= s.len: return 1
  let next = s[i+1]
  result = 1
  case c
  of ':':
    if next == '>': result = 2
  of '<', '>':
    if c == '<' and next in {'%', ':'}: result = 2
    elif next == c: result = if i + 2 < s.len and s[i+2] == '=': 3 else: 2
    elif next == '=': result = 2
  of '+', '&', '|':
    if next == c or next == '=': result = 2
  of '-':
    if next in {'-', '=', '>'}: result = 2
  of '=', '!', '*', '/', '%', '^':
    if next == '=' or c == '%' and next == '>': result = 2
  of '.':
    if next == '.' and i + 2 < s.len and s[i+2] == '.': result = 3
  else: discard

proc isNamePart(s: string; i: int): bool =
  ## Of a name. The preprocessor writes a letter outside of ASCII as `\U000000e9`.
  s[i] in Other or s[i] in Digits or (s[i] == '\\' and i + 1 < s.len and s[i + 1] in {'u', 'U'})

proc numberEnd(s: string; start: int): int =
  result = start
  while result < s.len and (s[result] in Digits or s[result] in Other or s[result] == '.' or
      (s[result] in {'+', '-'} and s[result-1] in {'e', 'E', 'p', 'P'} and
       (s[result-1] in {'p', 'P'} or not (s[start] == '0' and s[start+1] in {'x', 'X'})))): inc result

proc isPrefix(s: string; start, stop: int): bool =
  ## `L`, `u`, `U` or `u8` in front of a quote.
  result = stop < s.len and s[stop] in {'"', '\''}
  if result:
    let p = s.substr(start, stop - 1)
    result = p == "L" or p == "u" or p == "U" or p == "u8"

proc dropBrackets(w: var Words) =
  ## Removes the last tokens back to `[[`, an attribute of C23. One that changes the layout stays, as an error.
  var start = w.tokens.len - 2
  while start > 0 and not (isWord(w.tokens[start], LBracket) and isWord(w.tokens[start - 1], LBracket)):
    for part in ["packed", "align", "mode", "vector_size", "alias", "storage"]:
      if w.names[int(w.tokens[start].word)].contains(part): return
    dec start
  if start > 0: w.tokens.shrink start - 1

proc readTokens*(w: var Words; s: string) =
  ## Appends the tokens of the output of `cc -E`, and one `EndToken`.
  var x = Lexer(pos: 0, lineStart: 0, line: 1'i32, file: fileId(w, "<unknown>"), isNim: false)
  var isAttribute = false
  while x.pos < s.len:
    let c = s[x.pos]
    let start = x.pos
    var kind = SignToken
    if c == '\n':
      inc x.pos
      if not x.isNim: inc x.line
      x.lineStart = x.pos
      continue
    elif c in {' ', '\t', '\r', '\v', '\f'}:
      inc x.pos
      continue
    elif c == '#' and x.pos == x.lineStart:
      directive w, x, s
      continue
    elif c in Digits or (c == '.' and x.pos + 1 < s.len and s[x.pos+1] in Digits):
      kind = NumberToken
      x.pos = numberEnd(s, x.pos)
    elif isNamePart(s, x.pos):
      kind = NameToken
      while x.pos < s.len and (s[x.pos] in Plain or isNamePart(s, x.pos)): inc x.pos
      if isPrefix(s, start, x.pos):
        kind = if s[x.pos] == '"': TextToken else: CharToken
        x.pos = quoted(s, x.pos)
    elif c == '"':
      kind = TextToken
      x.pos = quoted(s, x.pos)
    elif c == '\'':
      kind = CharToken
      x.pos = quoted(s, x.pos)
    else: x.pos += signLength(s, x.pos)
    let word = wordAt(w, s, start, min(x.pos, s.len))
    if kind == NameToken and word == int32(ord(ExtensionW)): continue    # it changes nothing
    if kind == SignToken and word >= int32(ord(LastWord)) and w.problem.len == 0:
      w.problem = "the character " & w.names[int(word)]
    w.tokens.add Token(kind: kind, file: x.file, col: int32(start - x.lineStart), line: x.line, word: word)
    let last = w.tokens.len - 1
    if word == int32(ord(LBracket)) and last > 0 and isWord(w.tokens[last - 1], LBracket): isAttribute = true
    if isAttribute and word == int32(ord(RBracket)) and isWord(w.tokens[last - 1], RBracket):
      dropBrackets w
      isAttribute = false
  w.tokens.add Token(kind: EndToken, file: x.file, col: 0'i32, line: x.line, word: 0'i32)

proc addCode(dest: var seq[int32]; code: int32; wide: bool) =
  ## As UTF-8 if the elements are bytes.
  if wide or code < 0x80'i32: dest.add code
  elif code < 0x800'i32:
    dest.add 0xC0'i32 or (code shr 6'i32)
    dest.add 0x80'i32 or (code and 0x3f'i32)
  elif code < 0x10000'i32:
    dest.add 0xE0'i32 or (code shr 12'i32)
    dest.add 0x80'i32 or ((code shr 6'i32) and 0x3f'i32)
    dest.add 0x80'i32 or (code and 0x3f'i32)
  else:
    dest.add 0xF0'i32 or (code shr 18'i32)
    dest.add 0x80'i32 or ((code shr 12'i32) and 0x3f'i32)
    dest.add 0x80'i32 or ((code shr 6'i32) and 0x3f'i32)
    dest.add 0x80'i32 or (code and 0x3f'i32)

proc hexDigit(c: char): int32 =
  case c
  of '0'..'9': int32(ord(c) - ord('0'))
  of 'a'..'f': int32(ord(c) - ord('a') + 10)
  of 'A'..'F': int32(ord(c) - ord('A') + 10)
  else: -1'i32

proc decodeUtf8(s: string; i: var int): int32 =
  ## Of a wide text.
  let c = int32(ord(s[i]))
  inc i
  if c < 0xC0'i32: return c
  var more = if c >= 0xF0'i32: 3 elif c >= 0xE0'i32: 2 else: 1
  result = c and (0x3f'i32 shr int32(more))
  while more > 0 and i < s.len:
    result = (result shl 6'i32) or (int32(ord(s[i])) and 0x3f'i32)
    inc i
    dec more

proc elementSize*(literal: string): int =
  ## Of a text or character.
  if literal[0] == 'L' or literal[0] == 'U': 4
  elif literal[0] == 'u' and literal[1] != '8': 2
  else: 1

proc decode*(literal: string; dest: var seq[int32]; wide: bool) =
  ## Appends the elements of a text or character with its quotes, without the zero at the end. If `wide`, they have
  ## more than one byte.
  var i = 0
  while literal[i] notin {'"', '\''}: inc i
  inc i
  while i < literal.len - 1:
    if literal[i] != '\\':
      if wide: dest.add decodeUtf8(literal, i)
      else:
        dest.add int32(ord(literal[i]))
        inc i
      continue
    inc i
    let c = literal[i]
    inc i
    case c
    of 'n': dest.add 10'i32
    of 't': dest.add 9'i32
    of 'r': dest.add 13'i32
    of 'a': dest.add 7'i32
    of 'b': dest.add 8'i32
    of 'f': dest.add 12'i32
    of 'v': dest.add 11'i32
    of 'e', 'E': dest.add 27'i32
    of '0'..'7':
      var code = int32(ord(c) - ord('0'))
      for _ in 1 .. 2:
        if i < literal.len - 1 and literal[i] in {'0'..'7'}:
          code = code * 8'i32 + hexDigit(literal[i])
          inc i
      dest.add code
    of 'x':
      var code = 0'u32
      while i < literal.len - 1 and hexDigit(literal[i]) >= 0'i32:
        code = code * 16'u32 + uint32(hexDigit(literal[i]))
        inc i
      dest.add cast[int32](code)
    of 'u', 'U':
      var code = 0'i32
      for _ in 1 .. (if c == 'u': 4 else: 8):
        if i < literal.len - 1:
          code = code * 16'i32 + hexDigit(literal[i])
          inc i
      addCode dest, code, wide
    else: dest.add int32(ord(c))
