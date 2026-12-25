# The overflow flag at the limits of every integer type.
import std/syncio

proc add64(a, b: int): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a + b
    result = overflowFlag()

proc sub64(a, b: int): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a - b
    result = overflowFlag()

proc mul64(a, b: int): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a * b
    result = overflowFlag()

proc add32(a, b: int32): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a + b
    result = overflowFlag()

proc sub32(a, b: int32): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a - b
    result = overflowFlag()

proc mul32(a, b: int32): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a * b
    result = overflowFlag()

proc add16(a, b: int16): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a + b
    result = overflowFlag()

proc sub16(a, b: int16): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a - b
    result = overflowFlag()

proc mul16(a, b: int16): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a * b
    result = overflowFlag()

proc add8(a, b: int8): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a + b
    result = overflowFlag()

proc sub8(a, b: int8): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a - b
    result = overflowFlag()

proc mul8(a, b: int8): bool =
  {.keepOverflowFlag.}:
    let x {.used.} = a * b
    result = overflowFlag()

proc main =
  let wide = [0, 1, -1, 2, -2, 3, high(int), low(int), high(int) div 2, low(int) div 2, high(int) div 2 + 1,
              1 shl 32, -(1 shl 32), 1 shl 31, 3037000499, 3037000500, -3037000500, 0x1_0000_0001]
  for a in wide:
    var line = ""
    for b in wide:
      line.add (if add64(a, b): 'a' else: '.')
      line.add (if sub64(a, b): 's' else: '.')
      line.add (if mul64(a, b): 'm' else: '.')
    echo line
  let small = [0, 1, -1, 2, -2, 11, 12, -11, 127, -128, 64, -64]
  for a in small:
    var line = ""
    for b in small:
      line.add (if add8(int8(a), int8(b)): 'a' else: '.')
      line.add (if sub8(int8(a), int8(b)): 's' else: '.')
      line.add (if mul8(int8(a), int8(b)): 'm' else: '.')
      line.add (if add16(int16(a) * 256'i16, int16(b) * 256'i16): 'A' else: '.')
      line.add (if mul16(int16(a) * 16'i16, int16(b) * 16'i16): 'M' else: '.')
      line.add (if add32(int32(a) shl 24, int32(b) shl 24): 'a' else: '.')
      line.add (if sub32(int32(a) shl 24, int32(b) shl 24): 's' else: '.')
      line.add (if mul32(int32(a) shl 12, int32(b) shl 12): 'm' else: '.')
    echo line

main()
