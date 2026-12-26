## The numbers, characters and texts of a C file.

import std / strutils
import ctokens, cunit, cnodes

proc cStrtod(s: cstring; stop: nil pointer): float64 {.importc: "strtod", header: "<stdlib.h>".}
proc cStrtof(s: cstring; stop: nil pointer): float32 {.importc: "strtof", header: "<stdlib.h>".}

proc suffixStart(s: string; isHex: bool): int =
  ## Behind the digits and the exponent.
  result = 0
  var inPower = false
  while result < s.len:
    let c = s[result]
    if c in {'0'..'9', '.'} or (isHex and not inPower and c in {'a'..'f', 'A'..'F', 'x', 'X'}): inc result
    elif not inPower and (c in {'p', 'P'} or (c in {'e', 'E'} and not isHex)):
      inPower = true
      inc result
      if result < s.len and s[result] in {'+', '-'}: inc result
    else: break

proc realLiteral(u: CUnit; s: string; token: int): NodeId =
  let isHex = s.len > 1 and s[1] in {'x', 'X'}
  let start = suffixStart(s, isHex)
  var digits = s.substr(0, start - 1)
  let suffix = toLowerAscii(s.substr(start))
  case suffix
  of "f", "f32": result = u.realNode(float64(cStrtof(digits.toCString, nil)), FloatT, token)
  of "", "f64", "f32x": result = u.realNode(cStrtod(digits.toCString, nil), DoubleT, token)
  of "l", "w", "q", "f128", "f64x":
    result = u.oddNode((if suffix == "l": "long double" else: "the number " & s), LongDoubleT, token)
    let v = u.realNode(cStrtod(digits.toCString, nil), DoubleT, token)
    u.nodes[int(result)].a = v
  else:
    u.fail "the number " & s, token
    result = u.numberNode(0'i64, IntT, token)

proc integerType(v: uint64; isDecimal, isUnsigned: bool; longs: int): TypeId =
  ## The first type of the list in the standard that has the value.
  if longs == 0:
    if not isUnsigned and v <= 0x7fffffff'u64: return IntT
    if (isUnsigned or not isDecimal) and v <= 0xffffffff'u64: return UintT
  if longs <= 1:
    if not isUnsigned and v <= 0x7fffffffffffffff'u64: return LongT
    return UlongT
  result = if not isUnsigned and v <= 0x7fffffffffffffff'u64: LongLongT else: UlongLongT

proc literalNumber*(u: CUnit; s: string; token: int): NodeId =
  let isHex = s.len > 1 and s[1] in {'x', 'X'}
  let isBinary = s.len > 1 and s[0] == '0' and s[1] in {'b', 'B'}
  var isReal = false
  for c in s:
    if c == '.' or c in {'p', 'P'} or (c in {'e', 'E'} and not isHex): isReal = true
  if isReal: return u.realLiteral(s, token)
  var i = if isHex or isBinary: 2 else: 0
  let base = if isHex: 16'u64 elif isBinary: 2'u64 elif s[0] == '0': 8'u64 else: 10'u64
  var v = 0'u64
  while i < s.len:
    let d = "0123456789abcdef".find(toLowerAscii(s[i]))
    if d < 0 or uint64(d) >= base: break
    v = v * base + uint64(d)
    inc i
  var longs = 0
  var isUnsigned = false
  while i < s.len:
    if s[i] in {'u', 'U'}: isUnsigned = true
    elif s[i] in {'l', 'L'}: inc longs
    else:
      u.fail "the number " & s, token
      break
    inc i
  result = u.numberNode(cast[int64](v), integerType(v, base == 10'u64, isUnsigned, longs), token)

proc literalChar*(u: CUnit; s: string; token: int): NodeId =
  var elements: seq[int32] = @[]
  decode s, elements, elementSize(s) > 1
  if elements.len == 0:
    u.fail "the character " & s, token
    return u.numberNode(0'i64, IntT, token)
  if elementSize(s) > 1:        # the last one counts, in UTF-16 also the last half
    let typ = case s[0]
              of 'U': UintT
              of 'u': UshortT
              else: IntT
    var last = elements[elements.len - 1]
    if typ == UshortT and last > 0xffff'i32: last = 0xDC00'i32 or (last and 0x3ff'i32)
    return u.numberNode(u.wrapped(int64(last), typ), typ, token)
  if elements.len == 1: return u.numberNode(int64(cast[int8](elements[0] and 0xff'i32)), IntT, token)
  var v = 0'i32
  for e in elements: v = (v shl 8'i32) or (e and 0xff'i32)
  result = u.numberNode(int64(v), IntT, token)

proc textOf*(u: CUnit; elements: seq[int32]; size: int; elem: TypeId; token: int): NodeId =
  ## A text with a zero behind it. The bytes are in `u.texts`.
  var units: seq[int32] = @[]
  var bytes = ""
  for e in elements:
    if size == 2 and e > 0xffff'i32:       # two elements of UTF-16
      units.add 0xD7C0'i32 + (e shr 10'i32)
      units.add 0xDC00'i32 or (e and 0x3ff'i32)
    else: units.add e
  for e in units:
    for k in 0 ..< size: bytes.add char(uint8((e shr int32(8 * k)) and 0xff'i32))
  result = u.add((if size == 1: TextN else: WideTextN), u.arrayOf(elem, units.len + 1), token,
                 val = u.newText(bytes))
