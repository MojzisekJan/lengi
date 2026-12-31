## What the user sees when an error is found: the text with source lines, or one JSON object per line.

import std / [syncio, envvars, strutils, paths, files]
import values, messages

{.feature: "assumeSync".}      # lengi has one thread

type
  Place* = object
    ## One line of the call stack.
    pos*: SrcPos          ## in the program if a template or inline proc of the library was used there
    inlinedFrom*: SrcPos  ## the position in the library then, else without a file
    procName*: string     ## as in the Leng file

  ThreadStack* = object
    ## What another thread does.
    title*: string
    stack*: seq[Place]
    omitted*: int

  Step* = object
    ## What a thread did before, for a report about several threads.
    text*: string
    pos*: SrcPos
    callers*: seq[SrcPos]   ## of an allocation
    fromBlock*, toBlock*: int   ## in a cycle of `leak`: the numbers for `--track`

  CaptureNote* = object
    ## In a cycle of `leak`: a block that holds the variables which closures of a proc captured.
    heapBlock*: int        ## its number, 0 if the cycle has no such block
    owner*: string         ## the proc that declares the variables, as in the Leng file
    variable*: string      ## the one that leads around the cycle, "" if it is not known
    target*: int           ## the block that this variable refers to
    holder*: string        ## what has the closure, `b.onClick`, "" if it is not known
    holderBlock*: int      ## the block with the closure, 0 if no closure was found
    procName*: string      ## the closure, as in the Leng file
    pos*: SrcPos           ## where it is written
    captures*: bool        ## the code of the closure uses the variable
    sameBlock*: bool       ## the closure has `heapBlock` as its own environment

  Report* = object
    kind*: ErrorKind
    note*: string          ## not "": no error of the program that lengi found, but something it tells. `kind` is unused
    msg*: string
    stack*: seq[Place]      ## the innermost first
    omitted*: int          ## callers that are not in `stack`
    origins*: seq[Origin]  ## of the allocation it is about
    unsetName*: string     ## the variable where the bytes without a value began, "" for a heap block
    unset*: seq[Origin]    ## where that is, empty if it is not known
    heapBlock*: int        ## its number for `--track`, or 0
    showsHistory*: bool    ## this was the run with `--track`
    place*: string         ## for `--track` too: where the value was read that a check did not accept, or ""
    other*: string         ## "write by thread 1", the access that a data race conflicts with
    otherPos*: SrcPos
    steps*: seq[Step]       ## the ways to the locks of `lock-order`, the blocks of a cycle of `leak`
    omittedSteps*: int
    capture*: CaptureNote   ## of a cycle of `leak`
    count*: int            ## leaks of the same origin that this report stands for, or 0
    hookOrder*: string     ## for `broken-hook`: the calls that show it, or ""
    values*: seq[string]   ## for `broken-contract`: `x is 5`
    valuePos*: SrcPos      ## and where the program destroys `x`
    valueName*: string     ## of the variable `x` if it is declared on another line, or ""
    valueDeclared*: SrcPos
    help*: string          ## "" for that of the kind
    threads*: seq[ThreadStack]   ## all of them for a deadlock of several threads, `stack` is empty then
    thread*: int           ## where the error happened, 0 is the main thread
    created*: SrcPos       ## of that thread, without a file for the main thread
    forkedAt*: SrcPos      ## the `fork` that made this process, without a file for the first one
    threaded*: bool        ## the program has started threads, so the seed matters
    seed*: int
    order*: string         ## for `--order` when all orders are tried, else ""
    switches*: string      ## the text of `--switches`, or ""

  ColorMode* = enum
    AutoColor, AlwaysColor, NoColor

  Style* = object
    json*: bool
    color*: ColorMode

  Paint = object
    on: bool

const
  CountHelp* = "a reference was released that was not counted, for example by `GC_unref`, a wrong hook or a copy of the " &
    "bits, or a {.cursor.} field or variable was used after the last counted reference was gone. The history shows " &
    "each change of the count."
  Help*: array[ErrorKind, string] = [
    NullAccess: "the pointer is nil. Was it ever set, or did a call that returns nil on failure go unchecked?",
    InvalidPointer: "no data has this address. Perhaps it was computed, cast from a number, or it is the " &
      "address of a proc.",
    UseAfterFree: "a raw pointer does not keep its target alive. A seq or string may move to a new block when it " &
      "grows, so take the address again after that, or keep an index.",
    OutOfBounds: "check the index and the size that was allocated. Raw pointers and slices of them have no " &
      "bounds checks.",
    Misaligned: "a value of this type must start at a multiple of its alignment. Use copyMem to read it from a " &
      "byte buffer.",
    WriteToConst: "constants and string literals are read-only. Copy the value to a variable first.",
    UninitUse: "alloc and {.noinit.} variables start without a value. Set every byte before it is read, or use alloc0.",
    InvalidValue: "the memory does not hold a value of this type. Look for a cast, a copyMem or a C function that " &
      "wrote it, or a pointer cast to the wrong type.",
    DoubleFree: "the block was already freed at the place shown above. If two objects own it, their " &
      "type probably has a =destroy hook but no =copy or =wasMoved hook.",
    InvalidFree: "only the start of a block from alloc, alloc0 or realloc can be freed, not a place inside of it, a " &
      "variable or a literal.",
    BadCall: "the called proc or C function does not allow this call. If it was made through a proc pointer, compare " &
      "the types. For a C function, the manual lists the allowed arguments and the order of the calls.",
    DivByZero: "test the divisor before the division. C does not define the result, and x86 " &
      "processors stop the program.",
    BadShift: "the amount must be from 0 to the number of bits minus 1. Test it, or mask it with `and`.",
    BadConversion: "C does not define the result, and processors give different ones. Test the range before the " &
      "conversion, NaN is outside of every range.",
    Unreachable: "the Leng code of a proc with a result ends without `ret`. This is a mistake in the compiler, or a " &
      "{.noreturn.} proc came back.",
    StepLimit: "the limit of --max-steps was reached. Raise it if the program just needs longer.",
    TooDeep: "does every path of the recursion come to an end? lengi does not know the size of the real stack, " &
      "often it is 8 MB for the main thread and less for others. The compiled program can stop earlier than lengi.",
    Overlap: "the bytes may be copied in any order, so some can be overwritten before they are read. Use moveMem, for " &
      "C strings with the length plus 1, or copy to another place first.",
    DataRace: "protect the variable with a lock, make both accesses atomic, or join the thread first.",
    Deadlock: "take several locks always in the same order, do not lock a non-recursive mutex that the thread already " &
      "holds, and check the condition in a loop when waiting.",
    LockOrder: "take these locks in the same order in all threads. This run did not hang, which depends on the timing.",
    LockKept: "release the lock on every way out, `withLock` does that. A thread that waits for this lock later " &
      "waits forever.",
    UnfinishedThread: "join the thread before the main thread ends. If it may stop anywhere, detach it or end the " &
      "program with `quit`.",
    Panic: "the input leads to a failed check of the program: an index, a conversion, a division or an assertion.",
    Leak: "the program cannot reach this block any more. Free it on every way out, or let a ref, seq or =destroy " &
      "hook own it.",
    BrokenHook: "after =wasMoved(x), =destroy(x) must do nothing, and all other hooks must still work with x. A value and " &
      "its copy must be independent: each is destroyed once, in any order. =copy(x, x) must keep the value.",
    BrokenLaw: "a table loses keys or stores them twice when `==` and hash contradict each other. Compute the hash " &
      "only from what `==` compares, and in the same way.",
    BrokenContract: "the compiler relies on contracts and removes checks because of them, also on those that it could " &
      "not prove.",
    ChangedParam: "a `var` parameter needs its location for itself until the call ends, and any other parameter keeps " &
      "its value. Copy the value to a variable and pass that, or make the change through the parameter.",
    LostUpdate: "compute the new value while the lock is held. Or read the variable again after the lock was taken, and " &
      "begin again if it has changed.",
    Allocates: "a proc with the pragma noAlloc and the procs it calls must not take memory from the heap. Reserve it " &
      "before the call, or use a buffer of a fixed size.",
    Unsupported: "this is a limit of lengi and says nothing about your program. Other code for lengi can be " &
      "chosen with `when defined(lengi)`. See the limits in doc/guide.md."]

  OrderHelp* = "a sort gives a wrong or changing order with it. Compare one part after the other, where the next one " &
    "decides only when the parts before it are equal. Equal values need 0, and the difference of two numbers can " &
    "overflow."

  ArgumentHelp* = "C does not convert a variable argument to the type that the function reads. Correct the format " &
    "or the type in va_arg, or cast the argument. A constant needs its suffix, 0L for a long."

  CapacityHelp* = "the seq or string became shorter after the pointer was taken, or the pointer goes beyond its " &
    "length. Only the elements below `len` exist. The room behind them is kept for elements that are added later."

  VariableHelp* = "a variable exists until its block or proc ends, and pointers to it do not change that. Return or store " &
    "the value itself, or declare the variable where it lives as long as the pointer is used."

  ThreadVarHelp* = "each thread has its own copy of this variable, and the copy is gone when the thread ends. Pass the " &
    "value to the other thread instead of its address."

  CycleHelp* = "reference counting never frees refs that refer to each other. Set one of these fields to nil when " &
    "the objects are no longer needed, or declare it {.cursor.} if another ref keeps its target alive for as long " &
    "as the field is used. If the blocks are from alloc, free each of them with dealloc."

  ClosureHelp* = "a closure keeps the variables that it captures alive, and here one of them leads back to the " &
    "closure. Set the place that holds the closure to nil when the object is no longer needed, let the closure " &
    "capture a {.cursor.} copy of the variable if the object lives longer than the closure, or pass the object to " &
    "the closure as a parameter."

  OwnClosureHelp* = "a closure that another closure of the same proc captures is stored with the variables it uses " &
    "itself, and reference counting never frees such a block. Declare the captured one as a nested proc and call " &
    "it by its name, or make the variable nilable and set it to nil after the last call."

  RequiresHelp* = "the caller has to make sure that the clause of requires is true. The proc may rely on it, and the " &
    "compiler removes checks because of it."

  EnsuresHelp* = "the proc promises this to all callers, and the compiler removes checks in the callers because of it. " &
    "Correct the proc or the clause of ensures."

  LostRefHelp* = "A ref was overwritten or freed without =destroy, for example by zeroMem, copyMem or dealloc, or " &
    "`GC_unref` was not called after `GC_ref`."

proc cHelp(kind: ErrorKind): string =
  ## For an error in a C file, "" if the text in `Help` names nothing that only Nimony has.
  case kind
  of UseAfterFree: "a pointer does not keep its target alive. realloc may move a block, so use only the pointer that it " &
    "returned, also in place of copies of the old one."
  of Misaligned: "a value of this type must start at a multiple of its alignment. Use memcpy to read it from a byte buffer."
  of UninitUse: "local variables and the memory of malloc start without a value, also the new part after realloc. Set " &
    "every byte before it is read, or use calloc."
  of InvalidValue: "the memory does not hold a value of this type. Look for a cast, a memcpy or a union that wrote it, or " &
    "a pointer cast to the wrong type."
  of DoubleFree: "the block was already freed at the place shown above. Decide which part of the program owns it, and set " &
    "pointers to it to NULL after free."
  of InvalidFree: "only the start of a block from malloc, calloc or realloc can be freed, not a place inside of it, a " &
    "variable or a literal."
  of Overlap: "the bytes may be copied in any order, so some can be overwritten before they are read. Use memmove, for C " &
    "strings with the length plus 1, or copy to another place first."
  of LockKept: "release the lock on every way out. A thread that waits for this lock later waits forever."
  of Leak: "the program cannot reach this block any more. Free it on every way out."
  else: ""

proc threadVarHelp*(name: string; pos: SrcPos): string =
  let ofLibrary = libraryPart(pos.file) >= 0
  result = "the thread variable " & name & (if ofLibrary: " of the standard library" else: "") &
    " had this block when its thread ended, and Nimony does not destroy thread variables. " &
    (if ofLibrary: "The program cannot free it." else: "Empty it or set it to nil before the thread ends.")

proc continuations(text: string; at: int): int =
  ## How many bytes follow the byte at `at` in its UTF-8 character, -1 if that is none or a control character.
  let c = ord(text[at])
  result = if c < 0x80: 0 elif c in 0xc2 .. 0xdf: 1 elif c in 0xe0 .. 0xef: 2 elif c in 0xf0 .. 0xf4: 3 else: -1
  if c < 0x20 or c == 0x7f or at + result >= text.len: return -1
  for k in 1 .. result:
    if (ord(text[at + k]) and 0xc0) != 0x80: return -1
  if result > 0:
    let next = ord(text[at + 1])
    if (c == 0xc2 and next < 0xa0) or (c == 0xe0 and next < 0xa0) or (c == 0xed and next > 0x9f) or
        (c == 0xf0 and next < 0x90) or (c == 0xf4 and next > 0x8f): return -1

proc inCharacter(text: string; at: int): bool =
  ## The byte belongs to a complete UTF-8 character.
  var start = at
  while start > 0 and at - start < 3 and (ord(text[start]) and 0xc0) == 0x80: dec start
  result = start + continuations(text, start) >= at

proc printable*(text: string): string =
  ## A report can quote bytes of the program and names of files. Control characters would reach the terminal, and JSON
  ## must be UTF-8. They appear as `\x1b`.
  const Hex = "0123456789abcdef"
  result = ""
  var i = 0
  while i < text.len:
    let more = if text[i] == '\t': 0 else: continuations(text, i)
    if more < 0:
      result.add "\\x"
      result.add Hex[ord(text[i]) shr 4]
      result.add Hex[ord(text[i]) and 15]
    else:
      for k in 0 .. more: result.add text[i + k]
    i += max(more, 0) + 1

proc shortFile*(file: string): string =
  ## `std/syncio.nim` for a file of the standard library.
  printable(file.substr(max(libraryPart(file), 0)))

proc baseName(file: string): string =
  file.substr(file.rfind('/') + 1)

proc hexDigit(c: char): int =
  case c
  of '0'..'9': ord(c) - ord('0')
  of 'a'..'f': ord(c) - ord('a') + 10
  else: -1

proc decodeKey(key: string): string =
  ## `X4eode` is `Node`: the compiler writes some characters as X and two hex digits.
  result = ""
  var i = 0
  while i < key.len:
    if key[i] == 'X' and i + 2 < key.len and hexDigit(key[i+1]) >= 0 and hexDigit(key[i+2]) >= 0:
      result.add chr((hexDigit(key[i+1]) * 16 + hexDigit(key[i+2])) and 255)
      i += 3
    else:
      result.add key[i]
      inc i

proc typeOfHook(key: string): string =
  ## The type in the name of a generated hook, `ArefSX4eodeX2e0X2eabc` is `ref Node`. "" when it is not a plain name.
  var rest = key
  var prefix = ""
  if rest.startsWith("Aref"):
    prefix = "ref "
    rest = rest.substr(4)
  if not rest.startsWith("S"): return ""
  let sym = decodeKey(rest.substr(1))
  var i = 0
  while i + 1 < sym.len and not (sym[i] == '.' and sym[i+1] in {'0'..'9'}): inc i
  if i + 1 < sym.len: prefix & sym.substr(0, i - 1) else: ""

proc quoted(name: string): string =
  ## Operators in backticks, as in the source.
  if name.len == 0 or name[0] in {'a'..'z', 'A'..'Z', '_', '='}: name else: "`" & name & "`"

proc stateName(owner, part: string): string =
  ## Iterators and passive procs are cut into one proc for each part between two stops.
  if part == "init": owner & " (creation)"
  elif part.len > 1 and part[0] == 's' and part[1] in {'0'..'9'}: owner & " (part " & part.substr(1) & ")"
  else: owner

proc nimName*(name: string): string =
  ## The name in the source for one like `total_u2__module` that the compiler of Nim 2 has made, else "".
  const Signs = [("backslash", '\\'), ("percent", '%'), ("dollar", '$'), ("emark", '!'), ("qmark", '?'), ("minus", '-'),
                 ("slash", '/'), ("tilde", '~'), ("colon", ':'), ("roof", '^'), ("star", '*'), ("plus", '+'),
                 ("amp", '&'), ("dot", '.'), ("bar", '|'), ("eq", '='), ("lt", '<'), ("gt", '>'), ("at", '@')]
  const Digits = "0123456789ABCDEF"
  result = ""
  var i = name.rfind("_u")
  if i <= 0: return
  let first = i + 2
  var stop = first
  while stop < name.len and name[stop] in {'0'..'9'}: inc stop
  if stop == first or stop + 2 >= name.len or name[stop] != '_' or name[stop + 1] != '_': return
  let base = name.substr(0, i - 1)
  if not base.endsWith("_"): return base
  i = 0
  while i < base.len - 1:
    if base[i] == 'X' and i + 2 < base.len and Digits.find(base[i + 1]) >= 0 and Digits.find(base[i + 2]) >= 0:
      result.add char(Digits.find(base[i + 1]) * 16 + Digits.find(base[i + 2]))
      i += 3
      continue
    var size = 0
    for sign in Signs:
      if size == 0 and base.continuesWith(sign[0], i):
        result.add sign[1]
        size = sign[0].len
    if size == 0:
      result.add base[i]
      size = 1
    i += size

proc prettyName*(name, file: string): string =
  ## A name of the compiler in words. `file` is the one the code is in.
  let hook = name.find('_')
  let source = nimName(name)
  if source.len > 0: result = quoted(source)
  elif name == "NimMainModule": result = "the top level of " & baseName(file)
  elif name == "`ini": result = "the top level of " & baseName(file)
  elif name == "`main": result = "the start of the program"
  elif name.startsWith("`anonproc"): result = "an anonymous proc"
  elif name.startsWith("`cthunk"): result = "a proc made for a closure"
  elif name.startsWith("`"): result = "a proc made by the compiler"
  elif name.startsWith("=") and hook > 0:
    let typ = typeOfHook(name.substr(hook + 1))
    result = name.substr(0, hook - 1) & (if typ.len > 0: " of " & typ else: "")
  else:
    let i = name.rfind('`')
    if i > 0: result = stateName(quoted(name.substr(0, i - 1)), name.substr(i + 1))
    else: result = quoted(name)
  if name.startsWith("`anonproc"):
    let i = name.rfind('`')
    if i > 0: result = stateName(result, name.substr(i + 1))

proc prettyMessage(msg: string): string =
  ## Messages hold names of variables and procs too.
  result = ""
  for word in msg.split(' '):
    if result.len > 0: result.add ' '
    let source = nimName(word)
    if source.len > 0: result.add quoted(source)
    elif word.startsWith("`"): result.add "(made by the compiler)"
    elif word.startsWith("=") and word.find('_') > 0: result.add prettyName(word, "")
    else: result.add word

proc show*(pos: SrcPos): string =
  if pos.file.len == 0: "?"
  elif pos.col == 0'i32: shortFile(pos.file) & "(" & $pos.line & ")"
  else: shortFile(pos.file) & "(" & $pos.line & ", " & $pos.col & ")"

type SourceText = object
  file, text: string
  starts: seq[int]         ## of the lines

var sourceTexts: seq[SourceText] = @[]     ## the files that were shown, because a table asks for many lines of one

proc sourceText(file: string): int =
  ## The index in `sourceTexts`, -1 if the file cannot be read.
  for i in 0 ..< sourceTexts.len:
    if sourceTexts[i].file == file: return i
  if not fileExists(path(file)): return -1       # a pipe or a device could have no end
  var text = ""
  try: text = readFile(file)
  except: return -1
  var starts = @[0]
  for i in 0 ..< text.len:
    if text[i] == '\n': starts.add i + 1
  result = sourceTexts.len
  sourceTexts.add SourceText(file: file, text: text, starts: starts)

proc sourceLine*(pos: SrcPos; dest: var string): bool =
  ## False when the file cannot be read or has no such line.
  if pos.file.len == 0 or pos.line < 1'i32: return false
  let i = sourceText(fromStart(pos.file))
  let line = int(pos.line)
  if i < 0: return false
  dest = ""
  if line > sourceTexts[i].starts.len: return false
  let stop = if line < sourceTexts[i].starts.len: sourceTexts[i].starts[line] - 1 else: sourceTexts[i].text.len
  dest = sourceTexts[i].text.substr(sourceTexts[i].starts[line - 1], stop - 1)
  result = dest.len > 0

proc paint(p: Paint; code, s: string): string =
  if p.on: "\e[" & code & "m" & s & "\e[0m" else: s

proc red(p: Paint; s: string): string = paint(p, "1;31", s)
proc blue(p: Paint; s: string): string = paint(p, "1;34", s)
proc cyan(p: Paint; s: string): string = paint(p, "1;36", s)

proc isContinuation(c: char): bool {.inline.} = (ord(c) and 0xC0) == 0x80

proc window(line: var string; col: var int) =
  ## Cuts a very long line around the column.
  const Width = 150
  if line.len <= Width: return
  var first = max(0, min(col - 1 - Width div 2, line.len - Width))
  while first < line.len and isContinuation(line[first]): inc first
  var last = min(line.len, first + Width)
  while last < line.len and isContinuation(line[last]): inc last
  let head = if first > 0: "..." else: ""
  let tail = if last < line.len: "..." else: ""
  line = head & line.substr(first, last - 1) & tail
  col = col - first + head.len

proc addSnippet(s: var string; p: Paint; pos: SrcPos) =
  ## The source line with a caret under the column.
  var line = ""
  if not sourceLine(pos, line): return
  var col = int(pos.col)
  while line.len > 0 and line[line.len-1] in {'\r', ' ', '\t'}: line.setLen line.len - 1
  if line.len == 0: return
  window line, col
  var shown = ""
  var below = ""
  for i in 0 ..< line.len:
    let c = line[i]
    if c == '\t':
      shown.add "  "
      if i < col - 1: below.add "  "
    else:
      shown.add (if c < ' ': '?' else: c)
      if i < col - 1 and not isContinuation(c): below.add ' '
  let number = align($pos.line, 5)
  s.add blue(p, number & " |") & " " & printable(shown) & "\n"
  if pos.col > 0'i32: s.add blue(p, repeat(' ', number.len) & " |") & " " & below & red(p, "^") & "\n"

proc sameCall(a, b: Place): bool =
  a.procName == b.procName and a.pos.line == b.pos.line and a.pos.file == b.pos.file

proc isLibrary(s: Place): bool = libraryPart(s.pos.file) >= 0

proc snippetSite(stack: seq[Place]): int =
  ## The innermost call in the program itself: its source line is what the user can change.
  for i in 0 ..< stack.len:
    if not isLibrary(stack[i]): return i
  result = 0

proc placeInProgram*(stack: seq[Place]): SrcPos = (if stack.len > 0: stack[snippetSite(stack)].pos else: noPos())

proc roundsAt(stack: seq[Place]; at: int; size: var int): int =
  ## How often a group of calls follows itself, as in procs that call each other. Inlined ones make it longer. `size` is that of the group.
  result = 0
  for n in 2 .. 8:
    var k = at
    while k + n < stack.len and sameCall(stack[k], stack[k + n]): inc k
    if (k - at) div n >= 2:
      size = n
      return (k - at) div n

proc addStack(s: var string; p: Paint; stack: seq[Place]; omitted: int) =
  let marked = snippetSite(stack)
  var i = 0
  var roundEnd = -1       # of the group that is shown once
  var size, rounds = 0
  while i < stack.len:
    if i == roundEnd:
      s.add "  ... " & plural(rounds, "more round") & " of these " & $size & " calls\n"
      i += rounds * size
      if i >= stack.len: break
    if i > roundEnd and not isLibrary(stack[i]):
      rounds = if i + 1 < stack.len and sameCall(stack[i], stack[i+1]): 0 else: roundsAt(stack, i, size)
      if rounds > 0: roundEnd = i + size
    let site = stack[i]
    var next = i + 1
    if i > 0 and site.procName == "`main": discard   # its position says nothing
    else:
      if i > 0 and isLibrary(site):
        while next < stack.len and isLibrary(stack[next]): inc next
      if next > i + 1: s.add "  ... " & $(next - i) & " calls inside the standard library\n"
      else:
        s.add (if i == 0: "  at " else: "  called from ") & show(site.pos)
        if site.procName.len > 0: s.add " in " & prettyName(site.procName, site.pos.file)
        s.add "\n"
        if i == marked: addSnippet s, p, site.pos
        if site.inlinedFrom.file.len > 0: s.add "    inlined from " & show(site.inlinedFrom) & "\n"
        while next < stack.len and sameCall(site, stack[next]): inc next
        if next > i + 1: s.add "  ... " & plural(next - i - 1, "more call") & " from the same line\n"
    i = next
  if omitted > 0: s.add "  ... and " & plural(omitted, "more caller") & "\n"

proc sameLine(a, b: SrcPos): bool = a.line == b.line and a.file == b.file

proc hasLine(places: seq[SrcPos]; pos: SrcPos): bool =
  result = false
  for p in places:
    if sameLine(p, pos): return true

proc originPlaces(stack: seq[Place]; origin: Origin): seq[SrcPos] =
  ## Without the outer callers that are in the stack of the error too.
  result = @[origin.pos]
  for c in origin.callers: result.add c
  var known: seq[SrcPos] = @[]
  for site in stack: known.add site.pos
  while result.len > 1 and hasLine(known, result[result.len-1]): result.shrink result.len - 1

proc tellingPlace(places, others, shown: seq[SrcPos]): int =
  ## The one that gets the source line: not shown before, and if possible no part of the other origin. -1 for none.
  result = -1
  for i in 0 ..< places.len:
    if libraryPart(places[i].file) < 0 and not hasLine(shown, places[i]):
      if not hasLine(others, places[i]): return i
      if result < 0: result = i

proc addOrigins(s: var string; p: Paint; stack: seq[Place]; origins: seq[Origin]; titles: seq[string] = @[]) =
  ## Each origin below its title, if there are titles.
  var shown: seq[SrcPos] = @[]
  if stack.len > 0: shown.add stack[snippetSite(stack)].pos
  for i in 0 ..< origins.len:
    if i < titles.len: s.add "  " & titles[i] & "\n"
    let places = originPlaces(stack, origins[i])
    var others: seq[SrcPos] = @[]
    for k in 0 ..< origins.len:
      if k != i:
        for pos in originPlaces(stack, origins[k]): others.add pos
    let marked = tellingPlace(places, others, shown)
    for k in 0 ..< places.len:
      s.add (if k == 0: "  " & $origins[i].event & " at " else: "  called from ") & show(places[k]) & "\n"
      if k == marked: addSnippet s, p, places[k]
    if marked >= 0: shown.add places[marked]

proc addCycle(s: var string; p: Paint; blocks: seq[Step]) =
  var origins: seq[Origin] = @[]
  var titles: seq[string] = @[]
  for b in blocks:
    origins.add Origin(event: Allocated, pos: b.pos, callers: b.callers)
    titles.add b.text
  addOrigins s, p, @[], origins, titles

proc ownerText(c: CaptureNote): string =
  if c.owner == "`tlstmt": "the top level" else: prettyName(c.owner, c.pos.file)

proc closureText(c: CaptureNote): string =
  (if c.procName.startsWith("`"): "the closure" else: "the closure " & quoted(c.procName)) & " at " & show(c.pos)

proc addCapture(s: var string; p: Paint; c: CaptureNote) =
  if c.heapBlock == 0: return
  s.add "  block " & $c.heapBlock & " holds the variables of " & ownerText(c) & " that closures capture\n"
  let variable = if c.variable.len > 0: "its variable " & c.variable else: "it"
  let refers = variable & " refers to block " & $c.target
  if c.holderBlock == 0 or c.procName.len == 0:
    if c.variable.len > 0: s.add "  " & refers & "\n"
    return
  let holder = if c.holder.len > 0: c.holder else: "block " & $c.holderBlock
  if c.holderBlock == c.heapBlock:
    s.add "  " & variable & " holds " & closureText(c) &
      (if c.sameBlock: ", which uses these variables too\n" else: "\n")
  elif c.captures: s.add "  " & closureText(c) & " captures " & c.variable & ", and " & holder & " holds this closure\n"
  else:
    s.add "  " & refers & ", and " & holder & " holds " & closureText(c) &
      (if c.sameBlock: ", which keeps block " & $c.heapBlock & " alive\n" else: "\n")
  addSnippet s, p, c.pos

proc isInC(r: Report): bool =
  ## Whether the error is in a C file of the program. A leak has no stack, its block has an origin.
  let pos = if r.stack.len > 0: r.stack[0].pos elif r.origins.len > 0: r.origins[0].pos else: noPos()
  result = (pos.file.endsWith(".c") or pos.file.endsWith(".h")) and libraryPart(pos.file) < 0

proc helpOf(r: Report): string =
  result = r.help
  if result.len == 0 and isInC(r): result = cHelp(r.kind)
  if result.len == 0: result = Help[r.kind]

proc isTemporary(name: string): bool = name == "temporary" or name.find('`') >= 0

proc addUnset(s: var string; p: Paint; r: Report) =
  if r.unset.len == 0: return
  let places = originPlaces(r.stack, r.unset[0])
  for origin in r.origins:
    if origin.event == Allocated and origin.pos.col == places[0].col and sameLine(origin.pos, places[0]):
      return     # the report names this place already
  let what = if r.unsetName.len == 0: "the heap block allocated"
             elif isTemporary(r.unsetName): "the value created"
             else: "variable " & r.unsetName
  s.add "  the unset bytes come from " & what & " at " & show(places[0]) & "\n"
  if libraryPart(places[0].file) < 0: addSnippet s, p, places[0]
  for i in 1 ..< places.len: s.add "  called from " & show(places[i]) & "\n"

proc text*(r: Report; color: bool): string =
  ## Ends with a newline. The first line and the lines with a position keep their form, other programs read them.
  let p = Paint(on: color)
  result = if r.note.len > 0: "lengi: " & r.msg & "\n"
           else: red(p, "lengi: error: " & $r.kind) & ": " & printable(prettyMessage(r.msg)) & "\n"
  addStack result, p, r.stack, r.omitted
  for value in r.values: result.add "  " & printable(value) & "\n"
  if r.other.len > 0:
    result.add "  the " & r.other & " was at " & show(r.otherPos) & "\n"
    addSnippet result, p, r.otherPos
  if r.kind == Leak: addCycle result, p, r.steps
  else:
    for step in r.steps:
      result.add "  " & step.text & " at " & show(step.pos) & "\n"
      addSnippet result, p, step.pos
  if r.omittedSteps > 0: result.add "  ... and " & plural(r.omittedSteps, "more block") & "\n"
  addCapture result, p, r.capture
  if r.hookOrder.len > 0:
    result.add "  the test ran " & r.hookOrder & "\n"
    result.add "  x is the value "
    if r.valueName.len > 0: result.add "in " & prettyName(r.valueName, "") & ", declared at " & show(r.valueDeclared) & ", "
    result.add "that the program destroys at " & show(r.valuePos) & "\n"
    addSnippet result, p, r.valuePos
  for t in r.threads:
    result.add "  " & t.title & "\n"
    addStack result, p, t.stack, t.omitted
  addUnset result, p, r
  addOrigins result, p, r.stack, r.origins
  if r.created.file.len > 0: result.add "  in thread " & $r.thread & ", created at " & show(r.created) & "\n"
  if r.forkedAt.file.len > 0: result.add "  in the child process made by fork at " & show(r.forkedAt) & "\n"
  if r.order.len > 0 and r.seed == 0: result.add "  this run had --order:" & r.order & "\n"
  elif r.order.len > 0: result.add "  this run had --seed:" & $r.seed & " --order:" & r.order & "\n"
  elif r.threaded:
    let choices = if r.switches.len > 0: " --switches:" & r.switches else: ""
    result.add "  this run had --seed:" & $r.seed & choices & "\n"
  if r.place.len > 0: result.add "  see who wrote the value with --track:" & r.place & "\n"
  if r.heapBlock > 0 and not r.showsHistory: result.add "  see its history with --track:" & $r.heapBlock & "\n"
  if r.note.len == 0: result.add "  " & cyan(p, "help:") & " " & helpOf(r) & "\n"

proc addJson*(s: var string; value: string) =
  const Hex = "0123456789abcdef"
  s.add '"'
  for i in 0 ..< value.len:
    let c = value[i]
    case c
    of '"': s.add "\\\""
    of '\\': s.add "\\\\"
    of '\n': s.add "\\n"
    of '\t': s.add "\\t"
    else:
      if c < ' ':
        s.add "\\u00"
        s.add Hex[ord(c) shr 4]
        s.add Hex[ord(c) and 15]
      elif c >= '\x80' and not inCharacter(value, i): s.add "\\" & printable($c)
      else: s.add c
  s.add '"'

proc addPos*(s: var string; pos: SrcPos) =
  s.add "\"file\":"
  addJson s, pos.file
  s.add ",\"line\":" & $pos.line & ",\"col\":" & $pos.col

proc addCallers(s: var string; callers: seq[SrcPos]) =
  if callers.len == 0: return
  s.add ",\"callers\":["
  for i in 0 ..< callers.len:
    s.add (if i > 0: ",{" else: "{")
    addPos s, callers[i]
    s.add '}'
  s.add ']'

proc addStackJson(s: var string; stack: seq[Place]; omitted: int) =
  s.add ",\"stack\":["
  for i in 0 ..< stack.len:
    let site = stack[i]
    s.add (if i > 0: ",{" else: "{")
    addPos s, site.pos
    if site.procName.len > 0:
      s.add ",\"proc\":"
      addJson s, prettyName(site.procName, site.pos.file)
    s.add ",\"library\":" & (if isLibrary(site): "true" else: "false")
    if site.inlinedFrom.file.len > 0:
      s.add ",\"inlinedFrom\":{"
      addPos s, site.inlinedFrom
      s.add '}'
    s.add '}'
  s.add "],\"omitted\":" & $omitted

proc addPlace(s: var string; name: string; pos: SrcPos; callers: seq[SrcPos] = @[]) =
  s.add ",\"" & name & "\":{"
  addPos s, pos
  addCallers s, callers
  s.add '}'

proc addConflict(s: var string; r: Report) =
  if r.other.len == 0: return
  s.add ",\"conflict\":{\"access\":"
  addJson s, r.other
  s.add ','
  addPos s, r.otherPos
  s.add '}'

proc addCaptureJson(s: var string; c: CaptureNote) =
  if c.heapBlock == 0: return
  s.add ",\"closure\":{\"block\":" & $c.heapBlock & ",\"owner\":"
  addJson s, ownerText(c)
  if c.variable.len > 0:
    s.add ",\"variable\":"
    addJson s, c.variable
    s.add ",\"target\":" & $c.target
  if c.holderBlock > 0 and c.procName.len > 0:
    s.add ",\"holderBlock\":" & $c.holderBlock & ",\"holder\":"
    addJson s, c.holder
    s.add ",\"proc\":"
    addJson s, prettyName(c.procName, c.pos.file)
    s.add ",\"captures\":" & (if c.captures: "true," else: "false,")
    addPos s, c.pos
  s.add '}'

proc addSteps(s: var string; r: Report) =
  if r.steps.len > 0:
    s.add ",\"steps\":["
    for i in 0 ..< r.steps.len:
      s.add (if i > 0: ",{\"text\":" else: "{\"text\":")
      addJson s, r.steps[i].text
      s.add ','
      addPos s, r.steps[i].pos
      addCallers s, r.steps[i].callers
      if r.steps[i].fromBlock > 0:
        s.add ",\"fromBlock\":" & $r.steps[i].fromBlock & ",\"toBlock\":" & $r.steps[i].toBlock
      s.add '}'
    s.add ']'
  if r.omittedSteps > 0: s.add ",\"omittedSteps\":" & $r.omittedSteps
  addCaptureJson s, r.capture
  if r.count > 1: s.add ",\"count\":" & $r.count

proc addThreads(s: var string; r: Report) =
  if r.threads.len == 0: return
  s.add ",\"threads\":["
  for i in 0 ..< r.threads.len:
    s.add (if i > 0: ",{\"title\":" else: "{\"title\":")
    addJson s, r.threads[i].title
    addStackJson s, r.threads[i].stack, r.threads[i].omitted
    s.add '}'
  s.add ']'

proc json*(r: Report): string =
  ## One object on one line, with a newline. Nothing is shortened: files are whole paths.
  result = if r.note.len > 0: "{\"note\":" else: "{\"kind\":"
  addJson result, (if r.note.len > 0: r.note else: $r.kind)
  result.add ",\"message\":"
  addJson result, prettyMessage(r.msg)
  addStackJson result, r.stack, r.omitted
  if r.values.len > 0:
    result.add ",\"values\":["
    for i in 0 ..< r.values.len:
      if i > 0: result.add ','
      addJson result, r.values[i]
    result.add ']'
  addConflict result, r
  addSteps result, r
  addThreads result, r
  if r.hookOrder.len > 0:
    result.add ",\"order\":"
    addJson result, r.hookOrder
    addPlace result, "value", r.valuePos
    if r.valueName.len > 0: addPlace result, "declared", r.valueDeclared
  if r.threaded: result.add ",\"thread\":" & $r.thread & ",\"seed\":" & $r.seed
  if r.order.len > 0:
    result.add ",\"order\":"
    addJson result, r.order
  if r.switches.len > 0:
    result.add ",\"switches\":"
    addJson result, r.switches
  if r.created.file.len > 0: addPlace result, "created", r.created
  if r.forkedAt.file.len > 0: addPlace result, "forked", r.forkedAt
  if r.unset.len > 0:
    result.add ",\"unset\":{\"variable\":"
    addJson result, (if isTemporary(r.unsetName): "" else: r.unsetName)
    result.add ','
    addPos result, r.unset[0].pos
    addCallers result, r.unset[0].callers
    result.add '}'
  for origin in r.origins: addPlace result, $origin.event, origin.pos, origin.callers
  if r.heapBlock > 0: result.add ",\"block\":" & $r.heapBlock
  if r.place.len > 0:
    result.add ",\"place\":"
    addJson result, r.place
  if r.note.len == 0:
    result.add ",\"help\":"
    addJson result, helpOf(r)
  result.add "}\n"

proc eventLine*(what: string; stack: seq[Place]): string =
  ## One event in the history of a heap block or a variable: the place in the program, and up to nine callers on
  ## lines of their own. A place without a name is in a proc that was inlined.
  const Places = 10
  result = "lengi: " & what
  var last = -1
  var count = 0
  for i in 0 ..< stack.len:
    if count == 0 and stack[i].procName == "`ini" and isLibrary(stack[i]):
      # The start of a library module. Its caller is only an `import`.
      result.add " at " & show(stack[i].pos) & " in " & prettyName("`ini", stack[i].pos.file)
      break
    if isLibrary(stack[i]) or stack[i].procName == "`main" or count == Places: continue
    if last >= 0 and sameCall(stack[last], stack[i]): continue
    result.add (if count == 0: " at " else: "\n  called from ") & show(stack[i].pos)
    if stack[i].procName.len > 0: result.add " in " & prettyName(stack[i].procName, stack[i].pos.file)
    last = i
    inc count
  result.add "\n"

proc useColor*(mode: ColorMode): bool =
  case mode
  of AlwaysColor: true
  of NoColor: false
  of AutoColor: messagesOnTerminal() and getEnv("NO_COLOR").len == 0 and getEnv("TERM") != "dumb"

proc settleColor*(style: var Style) =
  ## Before the output of a run is kept: later nobody can see that it goes to a terminal.
  if style.color == AutoColor: style.color = if useColor(AutoColor): AlwaysColor else: NoColor

proc failedCheck*(stack: seq[Place]): int =
  ## The calls when the program ended itself: was that a failed `assert`, or a check that the compiler has added? The
  ## result is the index of the call that failed, or -1. The calls before it only print the message.
  const Checks = ["/std/assertions.nim", "/std/system/panics.nim"]
  result = -1
  for i in 0 ..< stack.len:
    for file in Checks:
      if stack[i].pos.file.endsWith(file): result = i + 1
      elif stack[i].inlinedFrom.file.endsWith(file): return i
    if not isLibrary(stack[i]): break
  if result == stack.len: result = -1

proc printIntended*(blocks, bytes: int; style: Style) =
  ## The blocks that `--leaks` does not report because of a comment in the program.
  if style.json:
    writeMessage "{\"note\":\"intended-leaks\",\"blocks\":" & $blocks & ",\"bytes\":" & $bytes & "}\n"
  else:
    writeMessage "lengi: " & plural(blocks, "lost heap block") & " with " & plural(bytes, "byte") &
      (if blocks == 1: " is" else: " in total are") & " marked as intended\n"

proc printStopped*(style: Style) =
  ## Behind the leaks of a program that did not come to its end.
  if style.json: writeMessage "{\"note\":\"leaks-at-stop\"}\n"
  else:
    writeMessage "lengi: the program was stopped, heap blocks that something still refers to are not listed\n"

proc printNoAllocUnchecked*(names: seq[string]; style: Style) =
  if style.json:
    var list = ""
    for name in names:
      if list.len > 0: list.add ','
      addJson list, name
    writeMessage "{\"note\":\"no-alloc-unchecked\",\"procs\":[" & list & "]}\n"
  else:
    writeMessage "lengi: noAlloc was not checked for " & names.join(", ") & ": " &
      (if names.len == 1: "it" else: "they") & " did not run as a proc of " & (if names.len == 1: "its" else: "their") &
      " own. The compiler puts a small proc into its callers, {.noinline.} prevents that\n"

proc print*(r: Report; style: Style) =
  if afterHalfLine() or not style.json and messagesOnTerminal(): writeMessage "\n"
  if style.json: writeMessage json(r)
  else:
    writeMessage text(r, useColor(style.color))
