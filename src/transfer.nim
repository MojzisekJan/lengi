## Bytes on their way between the simulated memory and the host, for C functions that lengi calls for the program. What
## such a function reads has to be initialised.

import values, memory, code, cnames

type
  Buffer* = seq[uint8]

proc buffer*(n: int): Buffer =
  ## One byte longer, so that `data` always has something to point to.
  newSeq[uint8](n + 1)

proc data*(s: var Buffer): pointer = cast[pointer](addr s[0])

proc textSize*(s: Buffer): int =
  ## With the zero.
  result = 1
  while s[result - 1] != 0'u8: inc result

proc textOf*(s: Buffer): string =
  ## Up to the zero.
  result = ""
  for i in 0 ..< textSize(s) - 1: result.add char(s[i])

proc int32Of*(s: Scalar): int32 {.inline.} = cast[int32](uint32(s.bits and 0xffffffff'u64))

proc limit*(s: Scalar): int {.inline.} = int(min(s.bits, uint64(high(int))))
  ## A `size_t` that may be larger than any block.

proc touch*(m: Machine; p: Pointer; n: int; write: bool) =
  ## Notes an access. Many functions read byte by byte, and a comparison reads from two strings in turn.
  if not m.notesTouches or n <= 0: return
  for i in countdown(m.touches.len - 1, max(m.touches.len - 2, 0)):
    let last = addr m.touches[i]
    if last.write == write and last.place.prov == p.prov and last.place.address + uint64(last.size) == p.address:
      last.size += n
      return
  m.touches.add Touch(place: p, size: n, write: write)

proc peekPart*(m: Machine; p: Pointer; n: int; dest: var Scalar): Failure {.inline.} =
  ## Up to 8 initialised bytes, without a note.
  result = ok()
  if not tryLoad(m.mem, p, n, 1, dest): result = loadScalar(m.mem, p, n, 1, dest)
  if not result.failed and not dest.init:
    result = failure(UninitUse, "a C function reads an uninitialised byte", p.prov, int32(originAt(m.mem, p, n)))

proc readPart*(m: Machine; p: Pointer; n: int; dest: var Scalar): Failure {.inline.} =
  ## Up to 8 initialised bytes.
  result = peekPart(m, p, n, dest)
  touch m, p, n, false

proc roomAt*(m: Machine; p: Pointer; n: int): int =
  ## The size of the buffer for a host call that writes up to `n` bytes to `p`. One byte behind the end of the block is
  ## enough to find the error, and a wrong `n` may be huge.
  let q = settled(m.mem, p)
  var base = 0'u64
  var size = 0'u64
  bounds m.mem, q.prov, base, size
  let offset = q.address - base
  let left = if offset <= size: size - offset else: 0'u64
  result = int(min(cast[uint64](n), left + 1'u64))

proc fetch*(m: Machine; p: Pointer; n: int; dest: var Buffer): Failure =
  dest = @[]
  result = if n != 0: checkRead(m.mem, p, n) else: ok()
  if result.failed: return
  let p = unbound(m.mem, p)
  dest = newSeqOfCap[uint8](n + 1)
  var s = unset()
  var done = 0
  while done < n:
    let part = min(8, n - done)
    result = readPart(m, p + done, part, s)
    if result.failed: return
    for i in 0 ..< part: dest.add uint8((s.bits shr uint64(8 * i)) and 0xff'u64)
    done += part
  if n == 0: dest.add 0'u8

proc put*(m: Machine; p: Pointer; data: Buffer; n: int): Failure =
  result = checkText(m.mem, p, n)
  if result.failed: return
  let p = unbound(m.mem, p)
  touch m, p, n, true
  var done = 0
  while done < n and not result.failed:
    let part = min(8, n - done)
    var bits = 0'u64
    for i in 0 ..< part: bits = bits or (uint64(data[done + i]) shl uint64(8 * i))
    result = storeScalar(m.mem, p + done, part, 1, Scalar(bits: bits, prov: NoAlloc, init: true))
    done += part

proc fetchText*(m: Machine; p: Pointer; most: int; dest: var Buffer): Failure =
  ## A C string without its zero, at most `most` bytes.
  dest = @[]
  result = ok()
  var s = unset()
  while dest.len < most:
    result = readPart(m, p + dest.len, 1, s)
    if result.failed or s.bits == 0'u64: return
    dest.add uint8(s.bits)

proc textLength*(m: Machine; p: Pointer; most: int; dest: var int): Failure =
  ## Of a C string, at most `most`.
  dest = 0
  result = ok()
  var s = unset()
  while dest < most:
    result = readPart(m, p + dest, 1, s)
    if result.failed or s.bits == 0'u64: return
    inc dest

proc fetchCString*(m: Machine; p: Pointer; dest: var Buffer): Failure =
  ## With the zero.
  result = fetchText(m, p, high(int), dest)
  if not result.failed: dest.add 0'u8

const MaxParts* = 1024'u64

type IoPart* = object
  ## A `struct iovec`.
  place*: Pointer
  size*: int

proc loadParts*(m: Machine; list: Pointer; count: int; dest: var seq[IoPart]): Failure =
  result = ok()
  for i in 0 ..< count:
    var place = number(0)
    var size = number(0)
    result = loadScalar(m.mem, list + 16 * i, 8, 8, place)
    if not result.failed: result = loadScalar(m.mem, list + 16 * i + 8, 8, 8, size)
    if result.failed: return
    if not place.init or not size.init:
      return failure(UninitUse, "a C function reads an uninitialised iovec", list.prov)
    dest.add IoPart(place: toPointer(place), size: cast[int](size.bits))
  touch m, list, 16 * count, false

proc total*(parts: seq[IoPart]): int =
  result = 0
  for part in parts: result += part.size

proc gather*(m: Machine; parts: seq[IoPart]; dest: var Buffer): Failure =
  ## One byte longer, as `buffer`.
  dest = @[]
  result = ok()
  for part in parts:
    var s: Buffer = @[]
    if part.size != 0: result = fetch(m, part.place, part.size, s)
    if result.failed: return
    for i in 0 ..< s.len: dest.add s[i]
  dest.add 0'u8

proc scatter*(m: Machine; parts: seq[IoPart]; data: Buffer; n: int): Failure =
  ## The first `n` bytes of `data`.
  result = ok()
  var at = 0
  for part in parts:
    var s = buffer(part.size)
    let size = min(part.size, n - at)
    for i in 0 ..< size: s[i] = data[at + i]
    result = put(m, part.place, s, size)
    if result.failed: return
    at += size

proc checkArgs*(f: CFn; a: Regs; n: int): Failure =
  for i in 0 ..< n:
    if not a[i].init: return failure(UninitUse, "argument " & $(i + 1) & " of the C function " & $f)
  result = ok()

proc misplaced*(f: CFn): Failure =
  ## For the `else` of a group of functions, so that one that is entered in the wrong group is found at its first call.
  failure(Unsupported, "C function " & $f & " in this place")
