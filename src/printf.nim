## The format strings of `printf`. The C library of the host formats each value, lengi checks the arguments.

import std / strutils
import values, code, transfer, arglists

type
  Spec = object
    ## One `%...` of a format.
    flags: string
    width: int
    precision: int         ## -1: none
    bits: int              ## of an integer argument
    letter: char

  Span* = object
    ## Bytes that a call has read as text.
    place*: Pointer
    size*: int

  Arguments = object
    regs: Regs
    next, count: int

proc formatInt(buf: pointer; size: int; format: cstring; v: int64): int32 {.importc: "snprintf", header: "<stdio.h>".}
proc formatFloat(buf: pointer; size: int; format: cstring; v: float): int32 {.
  importc: "snprintf", header: "<stdio.h>".}

proc take(m: Machine; a: var Arguments; dest: var Scalar; wanted: ArgKind; f: Buffer; start, last: int): Failure =
  ## The next argument, for the part of the format from `start` to `last`.
  if a.next >= a.count: return failure(BadCall, "the format string needs more arguments than the call has")
  if not fitsPassed(m.args, a.next, wanted):
    var part = ""
    for i in start .. last: part.add char(f[i])
    return wrongPassed(m.args, a.next, wanted, part)
  dest = a.regs[a.next]
  inc a.next
  result = ok()

const Largest = 1_000_000   ## width or precision, larger ones are not supported

proc number(m: Machine; f: Buffer; i: var int; a: var Arguments; dest: var int): Failure =
  ## A width or precision: digits or `*`.
  result = ok()
  dest = 0
  if i < f.len and f[i] == uint8('*'):
    inc i
    var s = unset()
    result = take(m, a, s, IntArg, f, i - 1, i - 1)
    dest = int(int32Of(s))
  else:
    while i < f.len and f[i] >= uint8('0') and f[i] <= uint8('9'):
      dest = min(dest * 10 + int(f[i]) - ord('0'), Largest + 1)
      inc i
  if not result.failed and abs(dest) > Largest:
    result = failure(Unsupported, "a format string with a width or precision above " & $Largest)

proc parse(m: Machine; f: Buffer; i: var int; a: var Arguments; spec: var Spec): Failure =
  ## `i` is behind the `%`.
  result = ok()
  spec = Spec(flags: "", width: 0, precision: -1, bits: 32, letter: '\0')
  while i < f.len and char(f[i]) in {'-', '+', ' ', '#', '0', '\''}:
    spec.flags.add char(f[i])
    inc i
  result = number(m, f, i, a, spec.width)
  if result.failed: return
  if spec.width < 0:
    spec.flags.add '-'
    spec.width = -spec.width
  if i < f.len and f[i] == uint8('.'):
    inc i
    result = number(m, f, i, a, spec.precision)
    if result.failed: return
  while i < f.len and char(f[i]) in {'h', 'l', 'j', 'z', 't', 'q'}:
    if f[i] == uint8('h'): spec.bits = spec.bits div 2
    else: spec.bits = 64
    inc i
  if i < f.len: spec.letter = char(f[i])
  inc i

proc narrow(bits: uint64; size: int; signed: bool): int64 =
  let shift = uint64(64 - size)
  if signed: cast[int64](bits shl shift) shr cast[int64](shift)
  else: cast[int64]((bits shl shift) shr shift)

proc formatted(buf: pointer; size: int; format: var string; isFloat: bool; s: Scalar; v: int64): int =
  int(if isFloat: formatFloat(buf, size, format.toCString, cast[float](s.bits))
      else: formatInt(buf, size, format.toCString, v))

proc addNumber(dest: var Buffer; spec: Spec; s: Scalar) =
  let isFloat = spec.letter in {'a', 'A', 'e', 'E', 'f', 'F', 'g', 'G'}
  let v = if spec.letter == 'p': cast[int64](s.bits) else: narrow(s.bits, spec.bits, spec.letter in {'d', 'i'})
  var format = "%" & spec.flags
  if spec.width > 0: format.add $spec.width
  if spec.precision >= 0: format.add "." & $spec.precision
  if not isFloat and spec.letter notin {'c', 'p'}: format.add "ll"
  format.add spec.letter
  var short {.noinit.}: array[64, uint8]
  let n = formatted(cast[pointer](addr short[0]), short.len, format, isFloat, s, v)
  if n < short.len:
    for i in 0 ..< n: dest.add short[i]
    return
  let start = dest.len
  dest.setLen start + n + 1      # one more for the zero
  discard formatted(cast[pointer](addr dest[start]), n + 1, format, isFloat, s, v)
  dest.shrink start + n

proc addPadding(dest: var Buffer; n: int) =
  for i in 0 ..< n: dest.add uint8(' ')

proc addText(dest: var Buffer; text: Buffer; spec: Spec) =
  ## `%s` with a width.
  let left = spec.flags.contains('-')
  if not left: addPadding dest, spec.width - text.len
  for c in text: dest.add c
  if left: addPadding dest, spec.width - text.len

proc isWide(spec: Spec): bool {.inline.} =
  ## `%ls` and `%lc`
  spec.bits == 64 and spec.letter in {'s', 'c'}

proc wantedKind(spec: Spec): ArgKind =
  case spec.letter
  of 'a', 'A', 'e', 'E', 'f', 'F', 'g', 'G': FloatArg
  of 'p', 's': PointerArg
  of 'c': IntArg         # `%lc` too
  else: (if spec.bits == 64: LongArg else: IntArg)

proc wideChar(s: Scalar; dest: var uint32): Failure =
  ## Without `setlocale`, which lengi does not know, the C library writes only these characters.
  dest = uint32(s.bits and 0xffffffff'u64)
  result = if dest > 127'u32: failure(Unsupported, "a format string with %ls or %lc and a character above 127") else: ok()

proc fetchWideText(m: Machine; p: Pointer; most: int; dest: var Buffer): Failure =
  ## An array of `wchar_t` up to its zero, at most `most` characters.
  dest = @[]
  result = ok()
  var s = unset()
  var c = 0'u32
  while dest.len < most:
    result = readPart(m, p + 4 * dest.len, 4, s)
    if not result.failed: result = wideChar(s, c)
    if result.failed or c == 0'u32: return
    dest.add uint8(c)

proc format*(m: Machine; format: Pointer; a: Regs; first, count: int; dest: var Buffer): Failure =
  ## `first` is the first argument behind the format, `count` the number of all.
  var texts: seq[Span] = @[]
  result = format(m, format, a, first, count, dest, texts)

proc format*(m: Machine; format: Pointer; a: Regs; first, count: int; dest: var Buffer; texts: var seq[Span]): Failure =
  ## `texts` gets the places of the format and of each `%s`, with their zeros.
  var f: Buffer = @[]
  dest = @[]
  result = fetchText(m, format, high(int), f)
  if result.failed: return
  texts.add Span(place: format, size: f.len + 1)
  var args = Arguments(regs: a, next: first, count: count)
  var i = 0
  while i < f.len:
    let start = i
    let c = f[i]
    inc i
    if c != uint8('%'): dest.add c
    elif i < f.len and f[i] == uint8('%'):
      dest.add c
      inc i
    else:
      var spec = Spec(flags: "", width: 0, precision: -1, bits: 32, letter: '\0')
      result = parse(m, f, i, args, spec)
      if result.failed: return
      if spec.letter notin {'d', 'i', 'u', 'x', 'X', 'o', 'c', 'p', 's', 'a', 'A', 'e', 'E', 'f', 'F', 'g', 'G'}:
        return failure(Unsupported, "a format string with %" & spec.letter)
      var s = unset()
      result = take(m, args, s, wantedKind(spec), f, start, i - 1)
      if result.failed: return
      if spec.letter == 's':
        var text: Buffer = @[]
        let most = if spec.precision >= 0: spec.precision else: high(int)
        result = if isWide(spec): fetchWideText(m, toPointer(s), most, text) else: fetchText(m, toPointer(s), most, text)
        if result.failed: return
        texts.add Span(place: toPointer(s), size: min(text.len + 1, most) * (if isWide(spec): 4 else: 1))
        addText dest, text, spec
      else:
        if isWide(spec):
          var c = 0'u32
          result = wideChar(s, c)
          if result.failed: return
        addNumber dest, spec, s
