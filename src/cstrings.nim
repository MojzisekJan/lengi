## `string.h`, `ctype.h` and the functions of `stdlib.h` that turn text into numbers. They read the simulated memory
## byte by byte and not further than C does. A pointer in the result keeps the block of the argument.

import std / [strutils, tables]
import values, memory, modules, code, cnames, transfer, externs, cmath

proc hostStrtol(s: pointer; stop: pointer; base: int32): int {.importc: "strtol", header: "<stdlib.h>".}
proc hostStrtoul(s: pointer; stop: pointer; base: int32): uint {.importc: "strtoul", header: "<stdlib.h>".}
proc hostStrtod(s: pointer; stop: pointer): float64 {.importc: "strtod", header: "<stdlib.h>".}
proc hostStrtof(s: pointer; stop: pointer): float32 {.importc: "strtof", header: "<stdlib.h>".}
proc hostStrerror(code: int32): unchecked cstring {.importc: "strerror", header: "<string.h>".}
proc hostIsalnum(c: int32): int32 {.importc: "isalnum", header: "<ctype.h>".}
proc hostIsalpha(c: int32): int32 {.importc: "isalpha", header: "<ctype.h>".}
proc hostIsblank(c: int32): int32 {.importc: "isblank", header: "<ctype.h>".}
proc hostIscntrl(c: int32): int32 {.importc: "iscntrl", header: "<ctype.h>".}
proc hostIsdigit(c: int32): int32 {.importc: "isdigit", header: "<ctype.h>".}
proc hostIsgraph(c: int32): int32 {.importc: "isgraph", header: "<ctype.h>".}
proc hostIslower(c: int32): int32 {.importc: "islower", header: "<ctype.h>".}
proc hostIsprint(c: int32): int32 {.importc: "isprint", header: "<ctype.h>".}
proc hostIspunct(c: int32): int32 {.importc: "ispunct", header: "<ctype.h>".}
proc hostIsspace(c: int32): int32 {.importc: "isspace", header: "<ctype.h>".}
proc hostIsupper(c: int32): int32 {.importc: "isupper", header: "<ctype.h>".}
proc hostIsxdigit(c: int32): int32 {.importc: "isxdigit", header: "<ctype.h>".}
proc hostTolower(c: int32): int32 {.importc: "tolower", header: "<ctype.h>".}
proc hostToupper(c: int32): int32 {.importc: "toupper", header: "<ctype.h>".}

proc charCall(f: CFn; c: int32; dest: var Scalar): Failure =
  if c < -1'i32 or c > 255'i32:
    return failure(BadCall, $f & " of " & $c & ", only EOF and 0 to 255 are allowed")
  var r = 0'i32
  result = ok()
  case f
  of FnIsalnum: r = hostIsalnum(c)
  of FnIsalpha: r = hostIsalpha(c)
  of FnIsblank: r = hostIsblank(c)
  of FnIscntrl: r = hostIscntrl(c)
  of FnIsdigit: r = hostIsdigit(c)
  of FnIsgraph: r = hostIsgraph(c)
  of FnIslower: r = hostIslower(c)
  of FnIsprint: r = hostIsprint(c)
  of FnIspunct: r = hostIspunct(c)
  of FnIsspace: r = hostIsspace(c)
  of FnIsupper: r = hostIsupper(c)
  of FnIsxdigit: r = hostIsxdigit(c)
  of FnTolower: r = hostTolower(c)
  of FnToupper: r = hostToupper(c)
  else: result = misplaced(f)
  dest = number(int(r))

proc readByte(m: Machine; p: Pointer; dest: var int): Failure =
  var s = unset()
  result = readPart(m, p, 1, s)
  dest = int(s.bits and 0xff'u64)

proc lowered(c: int): int = (if c >= ord('A') and c <= ord('Z'): c + 32 else: c)

proc compare(m: Machine; a: Regs; most: int; anyCase: bool; dest: var Scalar): Failure =
  result = ok()
  var x, y = 0
  for i in 0 ..< most:
    result = readByte(m, toPointer(a[0]) + i, x)
    if not result.failed: result = readByte(m, toPointer(a[1]) + i, y)
    if result.failed: return
    if anyCase:
      x = lowered(x)
      y = lowered(y)
    if x != y: dest = number(if x < y: -1 else: 1)
    if x != y or x == 0: return

proc copyText(m: Machine; f: CFn; to, src: Pointer; n, used, room: int): Failure =
  ## `n` bytes and zeros up to `room`. The function reads `used` bytes, which is `n` or also the zero.
  let written = roomAt(m, to, room)   # a wrong size may reach other blocks, but that is not an overlap
  if used > 0 and (to.address - src.address < uint64(used) or src.address - to.address < uint64(written)):
    return failure(Overlap, $f & " to a place that overlaps the string", to.prov)
  result = ok()
  if n > 0: result = copyBytes(m.mem, to, src, n)
  if not result.failed and room > n: result = fillBytes(m.mem, to + n, room - n, 0'u8)
  touch m, to, room, true

proc copyCall(m: Machine; f: CFn; a: Regs; dest: var Scalar): Failure =
  let most = if f in {FnStrncpy, FnStrncat}: limit(a[2]) else: high(int)
  var len, old = 0
  dest = a[0]
  result = textLength(m, toPointer(a[1]), most, len)
  if not result.failed and f in {FnStrcat, FnStrncat}: result = textLength(m, toPointer(a[0]), high(int), old)
  let room = if f == FnStrncpy: most else: len + 1   # strncpy fills the rest, and may write no zero
  if not result.failed and room > 0:
    result = copyText(m, f, toPointer(a[0]) + old, toPointer(a[1]), len, min(len + 1, most), room)

proc findChar(m: Machine; f: CFn; a: Regs; dest: var Scalar): Failure =
  ## The first or the last one. The zero at the end counts too.
  var p = toPointer(a[0])
  var c = 1
  result = ok()
  while c != 0:
    result = readByte(m, p, c)
    if result.failed: return
    if c == int(a[1].bits and 0xff'u64):
      dest = toScalar(p)
      if f == FnStrchr: return
    p = p + 1

proc findText(m: Machine; a: Regs; dest: var Scalar): Failure =
  ## Reads no further than needed, because a program may call it in a loop for a long text.
  var part: Buffer = @[]
  var p = toPointer(a[0])
  result = fetchText(m, toPointer(a[1]), high(int), part)
  while not result.failed:
    var i = 0
    var c = 1
    while i < part.len:
      result = readByte(m, p + i, c)
      if result.failed or c != int(part[i]): break
      inc i
    if result.failed or c == 0: return
    if i == part.len:
      dest = toScalar(p)
      return
    p = p + 1

proc span(m: Machine; p: Pointer; chars: Buffer; inside: bool; dest: var int): Failure =
  ## How many bytes from `p` on are among `chars`, or are not.
  dest = 0
  while true:
    var c = 0
    result = readByte(m, p + dest, c)
    if result.failed or c == 0 or (chars.find(uint8(c)) >= 0) != inside: return
    inc dest

proc spanCall(m: Machine; f: CFn; a: Regs; dest: var Scalar): Failure =
  var chars: Buffer = @[]
  var n, c = 0
  let p = toPointer(a[0])
  result = fetchText(m, toPointer(a[1]), high(int), chars)
  if not result.failed: result = span(m, p, chars, f == FnStrspn, n)
  if result.failed: return
  if f != FnStrpbrk: dest = number(n)
  else:
    result = readByte(m, p + n, c)
    if c != 0: dest = toScalar(p + n)

proc nextToken(m: Machine; f: CFn; a: Regs; save: Pointer; dest: var Scalar): Failure =
  ## Goes on at the address in `save` if the program gives no string.
  var start = a[0]
  var chars: Buffer = @[]
  result = fetchText(m, toPointer(a[1]), high(int), chars)
  if not result.failed and start.bits == 0'u64: result = loadScalar(m.mem, save, 8, 8, start)
  if result.failed: return
  if not start.init: return failure(UninitUse, $f & " reads an uninitialised pointer", save.prov)
  if start.bits == 0'u64: return
  var skipped, len, last = 0
  result = span(m, toPointer(start), chars, true, skipped)
  if result.failed: return
  let token = toPointer(start) + skipped
  result = span(m, token, chars, false, len)
  if not result.failed: result = readByte(m, token + len, last)
  if result.failed: return
  if len > 0: dest = toScalar(token)
  if last != 0: result = storeScalar(m.mem, token + len, 1, 1, number(0))
  if not result.failed: result = storeScalar(m.mem, save, 8, 8, toScalar(token + len + ord(last != 0)))
  touch m, token + len, ord(last != 0), true
  touch m, save, 8, true

proc duplicate(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  var len = 0
  result = textLength(m, toPointer(a[0]), (if f == FnStrndup: limit(a[1]) else: high(int)), len)
  if not result.failed: result = blockFor(m, h, len + 1, false, dest)
  if not result.failed and dest.bits != 0'u64:
    result = copyText(m, f, toPointer(dest), toPointer(a[0]), len, len, len + 1)

const Spaces = {' ', '\t'..'\r'}

proc binaryPrefix(text: Buffer): int =
  ## Where the `0b` of a number such as ` -0b101` is, -1 if it has none.
  result = 0
  while char(text[result]) in Spaces: inc result
  if char(text[result]) in {'+', '-'}: inc result
  if char(text[result]) != '0' or char(text[result + 1]) notin {'b', 'B'} or char(text[result + 2]) notin {'0', '1'}:
    result = -1

proc numberCall(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  ## The host gets all that may belong to a number. A byte that cannot be read is an error only if the host got there.
  const Chars = {'0'..'9', 'a'..'z', 'A'..'Z', '+', '-', '.', '_', '(', ')'}
  let p = toPointer(a[0])
  let hasStop = f >= FnStrtol
  var base = 10'i32
  if f in {FnStrtol, FnStrtoll, FnStrtoul, FnStrtoull} or f >= FnStrtol23: base = int32Of(a[2])
  var text: Buffer = @[]
  var c = ord(' ')
  var begun = false
  result = ok()
  while not result.failed and (char(c) in Chars or not begun and char(c) in Spaces):
    var s = unset()
    begun = begun or char(c) in Chars
    result = peekPart(m, p + text.len, 1, s)
    c = int(s.bits and 0xff'u64)
    text.add(if result.failed: 0'u8 else: uint8(c))
  let whole = text.len - 1
  text.add 0'u8
  var hidden = 0
  let prefix = if base == 0'i32 or base == 2'i32: binaryPrefix(text) else: -1
  if prefix >= 0:
    if f >= FnStrtol23:
      for i in prefix ..< text.len - 2: text[i] = text[i + 2]
      base = 2'i32
      hidden = 2
    elif m.prog.cBodies.hasKey(mainProc(m.prog)):
      text[prefix + 1] = 0'u8      # C17 has no such prefix. Code of Nimony is compiled with `_GNU_SOURCE`, as lengi is
  let start = data(text)
  var stop = start
  let place = cast[pointer](addr stop)
  case f
  of FnStrtoul, FnStrtoull, FnStrtoul23, FnStrtoull23:
    dest = Scalar(bits: uint64(hostStrtoul(start, place, base)), prov: NoAlloc, init: true)
  of FnAtof, FnStrtod: dest = ofF64(hostStrtod(start, place))
  of FnStrtof: dest = ofF32(hostStrtof(start, place))
  else: dest = number(hostStrtol(start, place, base))
  let used = cast[int](stop) - cast[int](start) + hidden
  touch m, p, used + 1, false
  if result.failed and used == whole: return
  result = ok()
  let isBadBase = base < 0'i32 or base == 1'i32 or base > 36'i32
  if hasStop and a[1].bits != 0'u64 and (defined(macosx) or not isBadBase):    # glibc leaves it alone then
    result = storeScalar(m.mem, toPointer(a[1]), 8, 8, toScalar(p + used))
    touch m, toPointer(a[1]), 8, true
  keepErrno m, h

proc textCall(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  case f
  of FnStrcmp: result = compare(m, a, high(int), false, dest)
  of FnStrncmp: result = compare(m, a, limit(a[2]), false, dest)
  of FnStrcasecmp: result = compare(m, a, high(int), true, dest)
  of FnStrncasecmp: result = compare(m, a, limit(a[2]), true, dest)
  of FnStrcpy, FnStrncpy, FnStrcat, FnStrncat: result = copyCall(m, f, a, dest)
  of FnStrchr, FnStrrchr: result = findChar(m, f, a, dest)
  of FnStrstr: result = findText(m, a, dest)
  of FnStrspn, FnStrcspn, FnStrpbrk: result = spanCall(m, f, a, dest)
  of FnStrnlen:
    var len = 0
    result = textLength(m, toPointer(a[0]), limit(a[1]), len)
    dest = number(len)
  of FnStrtok: result = nextToken(m, f, a, ownPlace(m, h, $f, 8), dest)
  of FnStrtokR: result = nextToken(m, f, a, toPointer(a[2]), dest)
  of FnStrdup, FnStrndup: result = duplicate(m, h, f, a, dest)
  of FnStrerror: result = ownText(m, h, f, int32Of(a[0]), hostStrerror(int32Of(a[0])), dest)
  else: result = misplaced(f)

proc stringCall*(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  if f >= FnIsalnum: result = charCall(f, int32Of(a[0]), dest)
  elif f >= FnAtoi: result = numberCall(m, h, f, a, dest)
  else: result = textCall(m, h, f, a, dest)
