## Tests of src/memory.nim: every error kind, provenance, copies, leaks, and a comparison with a byte array model.

import std/[syncio, strutils, monotimes]
import "../../src/values"
import "../../src/memory"
from "../../src/parts" import start, wantsFree
from "../../src/exclusive" import LoanKind, VarLoan, ValueLoan

{.feature: "assumeSync".}

var checks = 0
var errors = 0

proc check(cond: bool; what: string) =
  inc checks
  if not cond:
    inc errors
    echo "FAILED: ", what

proc fine(f: Failure; what: string) =
  check not f.failed, what & ": " & f.msg

proc fails(f: Failure; kind: ErrorKind; msg: string) =
  check f.failed, "no error, expected: " & msg
  if f.failed:
    check f.kind == kind, $f.kind & " instead of " & $kind & ": " & f.msg
    check f.msg == msg, "message: " & f.msg & "\n  expected: " & msg

proc pos(line: int): SrcPos = SrcPos(file: "t.nim", line: int32(line), col: 3'i32)
proc num(v: uint64): Scalar = Scalar(bits: v, prov: NoAlloc, init: true)
proc allocate(m: var Memory; size, align: int; class: AllocClass; name: string; pos: SrcPos): Pointer =
  let site = m.newSite(name, pos)
  result = m.allocate(size, align, class, site)
proc release(m: var Memory; p: Pointer; class: AllocClass; pos: SrcPos): Failure =
  let site = m.newSite("", pos)
  result = m.release(p, class, site)
proc block0(m: var Memory; size: int; name = "b"): Pointer = m.allocate(size, 8, HeapBlock, name, pos(1))
proc variable(m: var Memory; size: int; name = "v"): Pointer = m.allocate(size, 8, StackVar, name, pos(2))

proc originText(m: Memory; id: AllocId): string =
  result = ""
  for o in m.origins(id): result.add $o.event & " " & $o.pos.line & " "

proc testAccess() =
  var m = initMemory()
  var s = num(0)
  let p = m.block0(12)
  fine m.storeScalar(p, 8, 8, num(0x1122334455667788'u64)), "store"
  fine m.loadScalar(p, 8, 8, s), "load"
  check s.bits == 0x1122334455667788'u64 and s.init and s.prov == NoAlloc, "round trip"
  fine m.loadScalar(p + 2, 2, 2, s), "part"
  check s.bits == 0x5566'u64, "little endian part"
  fine m.loadScalar(p + 3, 4, 1, s), "unaligned"
  check s.bits == 0x22334455'u64, "unaligned value"
  fine m.loadScalar(p + 6, 4, 1, s), "half uninitialised"
  check not s.init, "partly uninitialised"
  fine m.storeScalar(p + 8, 4, 4, num(0xffffffff00000001'u64)), "tail"
  fine m.loadScalar(p + 6, 4, 1, s), "across cells"
  check s.bits == 0x00011122'u64 and s.init, "across cells value"

  fails m.loadScalar(nilPointer(), 4, 4, s), NullAccess, "4-byte read through a nil pointer"
  fails m.loadScalar(Pointer(address: 0'u64, prov: p.prov), 0, 1, s), NullAccess, "0-byte read through a nil pointer"
  fails m.storeScalar(Pointer(address: 8'u64, prov: NoAlloc), 1, 1, num(0)), NullAccess,
    "1-byte write at address 8, probably a field or element of nil"
  fails m.loadScalar(Pointer(address: p.address, prov: NoAlloc), 4, 4, s), InvalidPointer,
    "4-byte read at address " & $p.address & ", which is not a pointer to anything"
  fails m.loadScalar(Pointer(address: p.address, prov: AllocId(99)), 4, 4, s), InvalidPointer,
    "4-byte read at address " & $p.address & ", which is not a pointer to anything"
  fails m.loadScalar(Pointer(address: p.address, prov: AllocId(-5)), 4, 4, s), InvalidPointer,
    "4-byte read at address " & $p.address & ", which is not a pointer to anything"

  fails m.loadScalar(p + 8, 8, 8, s), OutOfBounds, "8-byte read at offset 8 of heap block b of 12 bytes"
  fails m.storeScalar(p + 12, 1, 1, num(0)), OutOfBounds, "1-byte write at offset 12 of heap block b of 12 bytes"
  fails m.loadScalar(p + -4, 4, 4, s), OutOfBounds, "4-byte read at offset -4 of heap block b of 12 bytes"
  let q = m.block0(16, "other")
  fails m.loadScalar(Pointer(address: q.address, prov: p.prov), 4, 4, s), OutOfBounds,
    "4-byte read at offset " & $(q.address - p.address) & " of heap block b of 12 bytes"
  fails m.loadScalar(p + high(int), 8, 1, s), OutOfBounds,
    "8-byte read at offset " & $high(int) & " of heap block b of 12 bytes"
  fails m.fillBytes(p + 4, high(int), 0'u8), OutOfBounds,
    $high(int) & "-byte write at offset 4 of heap block b of 12 bytes"
  fails m.fillBytes(p, -1, 0'u8), OutOfBounds,
    $high(uint64) & "-byte write (-1 as a signed number) at offset 0 of heap block b of 12 bytes"
  fails m.copyBytes(q, Pointer(address: high(uint64), prov: p.prov), 16), OutOfBounds,
    "16-byte read at offset " & $cast[int64](high(uint64) - p.address) & " of heap block b of 12 bytes"

  fails m.loadScalar(p + 2, 4, 4, s), Misaligned,
    "4-byte read at offset 2 of heap block b of 12 bytes needs alignment 4"
  fails m.storeScalar(p + 4, 8, 8, num(0)), Misaligned,
    "8-byte write at offset 4 of heap block b of 12 bytes needs alignment 8"
  fails m.loadScalar(p, 9, 1, s), Unsupported, "scalar of 9 bytes"
  fails m.storeScalar(p, 9, 1, num(0)), Unsupported, "scalar of 9 bytes"

  # nothing is read, so everything but nil is fine
  fine m.loadScalar(p + 12, 0, 1, s), "one past the end"
  fine m.storeScalar(p + 12, 0, 1, num(1)), "nothing written"
  fails m.storeScalar(p + 12, 9, 1, num(1)), OutOfBounds, "9-byte write at offset 12 of heap block b of 12 bytes"
  fine m.fillBytes(Pointer(address: 5'u64, prov: NoAlloc), 0, 1'u8), "zero size, no allocation"
  fine m.copyBytes(p + 100, q + 100, 0), "zero size copy"
  fails m.copyBytes(q, nilPointer(), 0), NullAccess, "0-byte read through a nil pointer"

  let f = m.allocate(8, 8, ProcAddr, "work", pos(3))
  fails m.loadScalar(f, 8, 8, s), InvalidPointer, "8-byte read of the code of proc work"
  fails m.loadScalar(f, 1, 1, s), InvalidPointer, "1-byte read of the code of proc work"

  let e = m.variable(0)
  let e2 = m.variable(0)
  check e.address != e2.address, "empty variables have different addresses"
  fails m.loadScalar(e, 1, 1, s), OutOfBounds, "1-byte read at offset 0 of variable v of 0 bytes"
  check m.allocate(1, 4096, Global, "g", pos(1)).address mod 4096'u64 == 0'u64, "big alignment"
  check m.allocate(-1, 8, HeapBlock, "", pos(1)).address == 0'u64, "negative size"
  check m.allocate(high(int), 8, HeapBlock, "", pos(1)).address == 0'u64, "too big for the host"

proc testRelease() =
  var m = initMemory()
  var s = num(0)
  var n = 0
  let p = m.block0(12)
  let v = m.variable(4)
  fine m.blockSize(p, n), "size"
  check n == 12, "requested size"
  fails m.blockSize(p + 4, n), InvalidFree, "size query of a pointer to offset 4 of heap block b of 12 bytes"
  fails m.release(p + 4, HeapBlock, pos(5)), InvalidFree, "release of a pointer to offset 4 of heap block b of 12 bytes"
  fails m.release(v, HeapBlock, pos(5)), InvalidFree, "release of variable v of 4 bytes, which is not a heap block"
  fails m.release(p, StackVar, pos(5)), InvalidFree,
    "release of heap block b of 12 bytes, which is not a variable of this kind"
  fails m.release(nilPointer(), HeapBlock, pos(5)), InvalidFree, "release of nil"
  fails m.release(Pointer(address: 77'u64, prov: NoAlloc), HeapBlock, pos(5)), InvalidFree,
    "release of address 77, which is not a pointer to anything"
  check originText(m, p.prov) == "allocated 1 ", "origin of a live block"
  fine m.release(p, HeapBlock, pos(7)), "free"
  check originText(m, p.prov) == "allocated 1 freed 7 ", "origins of a freed block"
  check m.origins(NoAlloc).len == 0, "no origins of nothing"
  check m.title(p.prov) == "heap block b of 12 bytes", "title"
  for id in [NoAlloc, AnyAlloc, AllocId(int32(v.prov) + 1)]:
    check m.title(id) == "no allocation" and m.origins(id).len == 0, "an id that nothing has"
    check m.allocationSite(id) == NoSite and not m.isAlive(id), "nor a place"
  check m.siteName(m.allocationSite(p.prov)) == "b" and m.siteName(m.siteOf(v.prov)) == "v", "the places"
  fails m.release(p, HeapBlock, pos(8)), DoubleFree, "release of released heap block b of 12 bytes"
  fails m.blockSize(p, n), UseAfterFree, "size query of released heap block b of 12 bytes"
  fails m.loadScalar(p, 4, 4, s), UseAfterFree, "4-byte read of released heap block b of 12 bytes"
  fails m.storeScalar(p + 100, 4, 4, s), UseAfterFree, "4-byte write of released heap block b of 12 bytes"
  check m.loadScalar(p, 4, 4, s).alloc == p.prov, "the failure names the allocation"
  fine m.release(v, StackVar, pos(9)), "end of a variable"
  fails m.loadScalar(v, 4, 4, s), UseAfterFree, "4-byte read of released variable v of 4 bytes"

proc testOldIds() =
  ## Ids are used again, but an old pointer must never reach the new owner.
  var m = initMemory()
  var s = num(0)
  let old = m.variable(8, "old")
  fine m.release(old, StackVar, pos(1)), "end"
  let holder = m.block0(8)
  var reused = nilPointer()
  for i in 0 ..< 20000:
    let v = m.variable(8, "loop")
    fine m.loadScalar(v, 8, 8, s), "loop variable"
    check not s.init, "a new variable is uninitialised"
    fine m.storeScalar(v, 8, 8, num(1)), "loop variable"
    if v.prov == old.prov:
      reused = v
      break
    fine m.release(v, StackVar, pos(2)), "end of loop variable"
  check reused.address != 0'u64, "the id is used again"
  let what = " a variable or heap block that was released long ago"
  let f = m.loadScalar(old, 8, 8, s)
  fails f, UseAfterFree, "8-byte read of" & what
  check f.alloc == NoAlloc, "no positions of the new owner"
  fails m.release(old, StackVar, pos(3)), DoubleFree, "release of" & what
  fails m.storeScalar(reused + -8, 8, 8, num(1)), OutOfBounds, "8-byte write at offset -8 of variable loop of 8 bytes"
  # an old pointer keeps nothing alive
  let b = m.block0(8)
  fine m.storeScalar(reused, 8, 8, toScalar(b)), "store"
  fine m.storeScalar(holder, 8, 8, toScalar(old)), "store"
  check m.leaks(@[holder]) == @[b.prov], "old pointer"
  check m.leaks(@[holder, reused]).len == 0, "new pointer"

proc testOldBlocks() =
  ## The same for heap blocks. Their ids wait much longer.
  var m = initMemory()
  var s = num(0)
  let old = m.block0(8, "old")
  let second = m.block0(8, "second")
  fine m.release(old, HeapBlock, pos(1)), "free"
  fine m.release(second, HeapBlock, pos(1)), "free"
  let holder = m.block0(24)
  var reused = nilPointer()
  var frees = 0
  while frees < 3_000_000 and reused.address == 0'u64:
    let b = m.block0(8, "new")
    if b.prov == old.prov or b.prov == second.prov: reused = b
    else:
      if m.release(b, HeapBlock, pos(2)).failed: break
      inc frees
  check reused.prov == old.prov, "the id that was released first is used first"
  check frees > 100_000, "a freed heap block is remembered for a long time"
  fails m.loadScalar(old, 8, 8, s), UseAfterFree, "8-byte read of a variable or heap block that was released long ago"
  fails m.release(old, HeapBlock, pos(3)), DoubleFree, "release of a variable or heap block that was released long ago"
  # the old pointer does not reach the new block, whatever comes behind it
  fine m.storeScalar(holder, 8, 8, toScalar(old)), "store"
  for off in [8, 16]: fine m.storeScalar(holder + off, 8, 8, num(high(uint64))), "store"
  check m.leaks(@[holder]) == @[reused.prov], "old pointer to a heap block"
  # one freed block gives one id, the others wait on
  check m.block0(8).prov != second.prov, "an id waits for the next free"
  fine m.release(reused, HeapBlock, pos(4)), "free of a block with a used id"
  check m.block0(8).prov == second.prov, "ids are used in the order of the frees"

proc testLoad8() =
  ## `tryLoad8` either does nothing or gives the same as `tryLoad`.
  var m = initMemory()
  let target = m.block0(8)
  let a = m.block0(40)
  let b = m.block0(40)
  fine m.storeScalar(a, 8, 8, num(0x1122334455667788'u64)), "store"
  fine m.storeScalar(a + 8, 8, 8, toScalar(target)), "store a pointer"
  fine m.storeScalar(a + 16, 4, 4, num(7)), "store half"
  fine m.storeScalar(a + 24, 8, 8, toScalar(target)), "store a pointer"
  fine m.storeScalar(a + 28, 1, 1, num(0)), "break the pointer"
  fine m.storeScalar(a + 32, 8, 8, num(3)), "store at the end"
  var fast = num(0)
  var slow = num(0)
  for off in 0 .. 40:
    let expected = off == 0 or off == 8 or off == 24 or off == 32
    fast = Scalar(bits: 99'u64, prov: target.prov, init: false)
    check m.tryLoad8(a + off, fast) == expected, "fast load at offset " & $off
    if expected:
      check m.tryLoad(a + off, 8, 8, slow), "load at offset " & $off
      check fast.bits == slow.bits and fast.init and slow.init and fast.prov == slow.prov, "same at offset " & $off
    else: check fast.bits == 99'u64 and not fast.init, "nothing done at offset " & $off
  check m.tryLoad8(a + 8, fast) and fast.prov == target.prov, "a pointer"
  check m.tryLoad8(a + 24, fast) and fast.prov == NoAlloc, "a broken pointer"
  check not m.tryLoad8(a + -8, fast), "before the block"
  let short = m.block0(12)
  fine m.fillBytes(short, 12, 1'u8), "fill"
  check m.tryLoad8(short, fast) and not m.tryLoad8(short + 8, fast), "only 4 bytes are left"
  check not m.tryLoad8(nilPointer(), fast), "nil"
  check not m.tryLoad8(Pointer(address: a.address, prov: NoAlloc), fast), "no pointer"
  # copies at any offset must not switch a block to one id per byte, `tryLoad8` refuses those
  for off in 1 .. 7:
    fine m.fillBytes(b, 40, 0'u8), "clear"
    fine m.copyBytes(b + off, a + 8, 8), "copy a pointer"
    check m.tryLoad8(b, fast), "one id per cell, offset " & $off
    check m.loadScalar(b + off, 8, 1, slow).failed == false and slow.prov == target.prov, "still a pointer"
    fine m.copyBytes(b + 24, b + off, 8), "copy it back"
    check m.tryLoad8(b + 24, fast) and fast.prov == target.prov, "one id per cell, back from offset " & $off
  # a part of a pointer beside bytes that are none
  fine m.fillBytes(b, 40, 0'u8), "clear"
  fine m.storeScalar(a + 32, 8, 8, toScalar(a)), "a second id in the next cell"
  fine m.storeScalar(a + 32, 4, 4, num(0)), "but not in its first half"
  fine m.copyBytes(b, a + 12, 8), "end of a pointer and the bytes behind it"
  check m.tryLoad8(b + 24, fast), "one id per cell"
  # two different pointers in one cell need one id per byte
  fine m.storeScalar(b, 8, 8, toScalar(target)), "store"
  fine m.storeScalar(b + 4, 8, 1, toScalar(a)), "store over its half"
  check not m.tryLoad8(b + 24, fast), "one id per byte"
  check m.loadScalar(b + 4, 8, 1, slow).failed == false and slow.prov == a.prov, "the second pointer"
  fine m.release(a, HeapBlock, pos(2)), "free"
  check not m.tryLoad8(a, fast), "a released block"

proc copyTime(m: var Memory; dest, src: Pointer; size: int): int64 =
  ## The best of some runs, so that a busy machine does not matter.
  result = high(int64)
  for _ in 0 ..< 20:
    let start = ticks(getMonoTime())
    fine m.copyBytes(dest, src, size), "copy"
    result = min(result, ticks(getMonoTime()) - start)

proc testFastCopy() =
  ## Copies of whole cells have a loop of their own. Only the time shows it, about 16 times less when this was written.
  var m = initMemory()
  let a = m.block0(80008)
  let b = m.block0(80008)
  let whole = m.copyTime(b, a, 80000)
  let shifted = m.copyTime(b, a + 1, 80000)
  check whole * 3'i64 < shifted, "whole cells take " & $whole & " ns, others " & $shifted & " ns"

proc testFreeze() =
  var m = initMemory()
  var s = num(0)
  let c = m.allocate(8, 8, ConstData, "limits", pos(1))
  let v = m.variable(8)
  fine m.storeScalar(c, 8, 8, num(5)), "initial value"
  m.freeze(c)
  let msg = " to read-only constant limits of 8 bytes"
  fails m.storeScalar(c, 4, 4, num(6)), WriteToConst, "4-byte write" & msg
  fails m.fillBytes(c, 8, 0'u8), WriteToConst, "8-byte write" & msg
  fails m.copyBytes(c, c, 8), WriteToConst, "8-byte write" & msg
  fails m.storeScalar(c + 1, 4, 4, num(6)), Misaligned,
    "4-byte write at offset 1 of constant limits of 8 bytes needs alignment 4"
  fails m.storeScalar(c, 1, 1, num(6)), WriteToConst, "1-byte write" & msg
  fine m.fillBytes(c, 0, 0'u8), "nothing written"
  fine m.copyBytes(v, c, 8), "read of a constant"
  fine m.loadScalar(v, 8, 8, s), "load"
  check s.bits == 5'u64, "constant unchanged"

proc testUninit() =
  var m = initMemory()
  var s = num(0)
  let a = m.variable(16)
  let b = m.variable(16)
  fine m.loadScalar(a, 8, 8, s), "a load of uninitialised bytes is no error here"
  check not s.init, "uninitialised"
  fine m.storeScalar(a + 1, 1, 1, num(7)), "one byte"
  fine m.copyBytes(b + 2, a, 4), "copy"
  for i in 0 ..< 16:
    fine m.loadScalar(b + i, 1, 1, s), "byte"
    check s.init == (i == 3), "only byte 3 is initialised"
  fine m.fillBytes(a + 3, 9, 0xab'u8), "fill"
  fine m.loadScalar(a + 4, 8, 4, s), "load"
  check s.init and s.bits == 0xabababababababab'u64, "filled"
  fine m.loadScalar(a + 5, 8, 1, s), "load"
  check not s.init, "one byte too far"
  fine m.storeScalar(a + 4, 8, 4, Scalar(bits: 1'u64, prov: NoAlloc, init: false)), "store uninitialised"
  fine m.loadScalar(a + 4, 1, 1, s), "load"
  check not s.init, "uninitialised again"

proc testPointers() =
  var m = initMemory()
  var s = num(0)
  let x = m.block0(8, "x")
  let y = m.block0(8, "y")
  let a = m.variable(32)
  let b = m.variable(40)
  fine m.storeScalar(a, 8, 8, toScalar(x + 4)), "store"
  fine m.copyBytes(b + 3, a, 8), "to an unaligned place"
  fine m.loadScalar(b + 3, 8, 1, s), "load"
  check s.prov == x.prov and s.bits == x.address + 4'u64, "unaligned pointer"

  fine m.copyBytes(b + 16, a, 5), "first part"
  fine m.loadScalar(b + 16, 8, 8, s), "load"
  check s.prov == NoAlloc and not s.init, "part of a pointer is not a pointer"
  fine m.copyBytes(b + 21, a + 5, 3), "second part"
  fine m.loadScalar(b + 16, 8, 8, s), "load"
  check s.prov == x.prov and s.bits == x.address + 4'u64 and s.init, "both parts together"

  for i in 0 ..< 8:
    fine m.loadScalar(a + i, 1, 1, s), "byte of a pointer"
    fine m.storeScalar(b + 32 + i, 1, 1, s), "byte of a pointer"
  fine m.loadScalar(b + 32, 8, 8, s), "load"
  check s.prov == x.prov, "copied by a loop"

  fine m.storeScalar(b + 34, 1, 1, num(1)), "damage"
  fine m.loadScalar(b + 32, 8, 8, s), "load"
  check s.prov == NoAlloc and s.init, "damaged pointer"
  fine m.fillBytes(a, 8, 0'u8), "clear"
  fine m.loadScalar(a, 8, 8, s), "load"
  check s.prov == NoAlloc and s.bits == 0'u64, "cleared pointer"

  # two pointers that share a cell
  fine m.storeScalar(a + 4, 8, 4, toScalar(x)), "packed"
  fine m.storeScalar(a + 12, 8, 4, toScalar(y)), "packed"
  fine m.loadScalar(a + 4, 8, 4, s), "load"
  check toPointer(s) == x, "first packed pointer"
  fine m.loadScalar(a + 12, 8, 4, s), "load"
  check toPointer(s) == y, "second packed pointer"
  fine m.loadScalar(a + 8, 8, 8, s), "load"
  check s.prov == NoAlloc and s.init, "half of each"
  fine m.copyBytes(b, a, 24), "copy to an allocation with one id per cell"
  fine m.loadScalar(b + 12, 8, 4, s), "load"
  check toPointer(s) == y, "packed pointer after a copy"
  check m.leaks(@[b]).len == 0, "packed pointers count for leaks"

proc testAnyAlloc() =
  ## A pointer without a known allocation gets the one at its address.
  var m = initMemory()
  var s = num(0)
  let a = m.block0(16, "a")
  let b = m.block0(16, "b")
  let open = Pointer(address: b.address + 8'u64, prov: AnyAlloc)
  fine m.storeScalar(open, 8, 8, num(7'u64)), "store"
  fine m.loadScalar(b + 8, 8, 8, s), "load"
  check s.bits == 7'u64, "stored in the right block"
  check m.settled(a).prov == a.prov, "a known allocation stays"
  for i in 1 .. 5000:   # more than the index takes before it starts over
    let v = m.variable(8)
    if i mod 1000 == 0:
      check m.settled(Pointer(address: v.address + 7'u64, prov: AnyAlloc)).prov == v.prov, "a new variable"
    fine m.release(v, StackVar, pos(1)), "end"
  check m.settled(open).prov == b.prov, "still there"
  let empty = m.block0(0, "empty")
  check m.settled(Pointer(address: empty.address, prov: AnyAlloc)).prov == empty.prov, "a block without bytes"
  check m.settled(Pointer(address: 5'u64, prov: AnyAlloc)).prov == NoAlloc, "below everything"
  check m.settled(b + 16).prov == b.prov, "the end of a known block"
  check m.settled(Pointer(address: b.address + 16'u64, prov: AnyAlloc)).prov == NoAlloc, "the gap"
  fine m.release(Pointer(address: b.address, prov: AnyAlloc), HeapBlock, pos(1)), "free"
  fails m.loadScalar(open, 8, 8, s), UseAfterFree, "8-byte read of released heap block b of 16 bytes"

proc testOldAddresses() =
  ## The index of the addresses is made when their order is not that of the ids any more.
  var m = initMemory()
  var last = m.variable(8)
  for i in 0 ..< 2000:
    fine m.release(last, StackVar, pos(1)), "end"
    last = m.variable(8)
  let others = [last, m.block0(8), m.variable(8)]    # `last` has a used id
  for p in others: check m.settled(Pointer(address: p.address + 3'u64, prov: AnyAlloc)).prov == p.prov, "found by its address"

proc testBigBlocks() =
  ## Released blocks give their memory back, or the address space of the host would not be enough.
  var m = initMemory()
  let site = m.newSite("big", pos(1))
  for i in 0 ..< 70000:
    let p = m.allocate(1 shl 30, 8, HeapBlock, site)
    if p.address == 0'u64 or m.release(p, HeapBlock, site).failed:
      check false, "no memory after " & $i & " blocks"
      return

proc testCosts() =
  ## Two blocks from one place, only one of them is read.
  var m = initMemory()
  countCosts m
  let site = newSite(m, "", SrcPos(file: "a.nim", line: 7'i32, col: 1'i32))
  let a = m.allocate(16, 8, HeapBlock, site)
  let b = m.allocate(16, 8, HeapBlock, site)
  var s = unset()
  fine m.storeScalar(a, 8, 8, number(5)), "store into an unread block"
  fine m.copyBytes(b, a, 8), "copy between unread blocks"
  fine m.fillBytes(b + 8, 8, 1'u8), "fill an unread block"
  fails m.storeScalar(b + 16, 8, 8, number(5)), OutOfBounds, "8-byte write at offset 16 of heap block of 16 bytes"
  check heapInUse(m) == 32, "unread blocks are in use"
  fine m.loadScalar(a, 8, 8, s), "load"
  check s.bits == 5'u64, "the value"
  fine m.release(a, HeapBlock, site), "free"
  fine m.release(b, HeapBlock, site), "free unread"
  let costs = m.costs()
  check costs.len == 1 and costs[0][1].blocks == 2 and costs[0][1].bytes == 32 and costs[0][1].unread == 1, "costs"
  check costs[0][1].unknown == 0 and costs[0][1].kept == 0 and costs[0][1].copied == 0, "nothing else"

proc testCostsOfPlaces() =
  ## Another place pays for a block, blocks that stay, and copied bytes.
  var m = initMemory()
  countCosts m
  let library = newSite(m, "", SrcPos(file: "lib.nim", line: 7'i32, col: 1'i32))
  let caller = newSite(m, "", SrcPos(file: "a.nim", line: 9'i32, col: 1'i32))
  let a = m.allocate(16, 8, HeapBlock, library)
  let b = m.allocate(40, 8, HeapBlock, library)
  let v = m.variable(16)
  chargeTo m, b.prov, caller
  countCopy m, caller, b, 5
  countCopy m, caller, v, 7
  setSource m, b.prov, NoAlloc
  fine m.fillBytes(a, 16, 1'u8), "fill"
  fine m.copyBytes(v, a, 1), "one byte is a read too"
  fine m.release(a, HeapBlock, library), "free"
  let costs = m.costs()
  check costs.len == 2, "two places"
  if costs.len == 2:
    let x = costs[0][1]
    let y = costs[1][1]
    check costs[0][0].line == 7'i32 and x.blocks == 1 and x.bytes == 16 and x.kept == 0 and x.unread == 0, "the library"
    check costs[1][0].line == 9'i32 and y.blocks == 1 and y.bytes == 40 and y.copied == 5, "the caller"
    check y.kept == 1 and y.lastKept == 2 and y.unknown == 1, "a block that stays"

proc testRefCount() =
  var m = initMemory()
  countCosts m
  let site = newSite(m, "", SrcPos(file: "a.nim", line: 7'i32, col: 1'i32))
  let a = m.allocate(16, 8, HeapBlock, site)
  let v = m.variable(8)
  var word = 0'i64
  check m.refCount(a, word) == 0, "the first word of a new block is no number"
  fine m.storeScalar(a, 8, 8, number(2)), "store the count"
  check m.refCount(a, word) == 1 and word == 2'i64, "the count of a block that was not read"
  check m.refCount(a + 8, word) == 0, "not the start of the block"
  check m.refCount(v, word) == 0, "a variable"
  fine m.storeScalar(a, 8, 8, toScalar(v)), "store a pointer"
  check m.refCount(a, word) == 0, "a pointer is no count"
  fine m.release(a, HeapBlock, site), "free"
  check m.refCount(a, word) == 0, "a freed block"
  check m.costs()[0][1].unread == 1, "to ask for the count is no read"

proc copyFor(m: var Memory; source: Pointer; site: Site): Pointer =
  ## What `=dup` of a seq with two items does.
  result = m.allocate(16, 8, HeapBlock, site)
  countContents m, result.prov
  for at in [0, 8]:
    var s = unset()
    fine m.loadScalar(source + at, 8, 8, s), "load an item"
    fine m.storeScalar(result + at, 8, 8, s), "store an item"
    if m.event.kind == Filled:
      m.event.kind = NoEvent
      setSource m, result.prov, source.prov

proc needlessAfter(change: int): int =
  ## A block and its copy. Before both are released: 0 nothing, 1 the original changes, 2 the copy changes, 3 the original
  ## is released before the copy changes, 4 the copy is copied again and that one changes, 5 and 6 the original changes by
  ## a copy and by a fill, 7 the copy is not filled in order, then read and changed.
  var m = initMemory()
  countCosts m
  let site = newSite(m, "", SrcPos(file: "a.nim", line: 7'i32, col: 1'i32))
  let a = m.allocate(16, 8, HeapBlock, site)
  fine m.fillBytes(a, 16, 1'u8), "fill"
  let b = copyFor(m, a, site)
  case change
  of 1: fine m.storeScalar(a, 8, 8, number(5)), "store into the original"
  of 2: fine m.fillBytes(b + 8, 8, 0'u8), "fill the copy"
  of 3:
    fine m.release(a, HeapBlock, site), "free the original"
    fine m.storeScalar(b, 8, 8, number(5)), "store into the copy"
  of 4:
    let c = copyFor(m, b, site)
    fine m.copyBytes(c, a + 8, 8), "copy into the second copy"
    fine m.release(c, HeapBlock, site), "free the second copy"
  of 5: fine m.copyBytes(a, a + 8, 8), "copy into the original"
  of 6: fine m.fillBytes(a, 8, 3'u8), "fill the original"
  of 7:
    fine m.storeScalar(b, 8, 8, number(5)), "store at the start again"
    var s = unset()
    fine m.loadScalar(b, 8, 8, s), "read the copy"
    fine m.storeScalar(b, 8, 8, number(6)), "store into the copy"
  else: discard
  if change != 3: fine m.release(a, HeapBlock, site), "free the original"
  fine m.release(b, HeapBlock, site), "free the copy"
  result = m.costs()[0][1].needless

proc testCopies() =
  check needlessAfter(0) == 1, "nothing changed"
  check needlessAfter(1) == 0, "the original changed"
  check needlessAfter(2) == 0, "the copy changed"
  check needlessAfter(3) == 1, "the original was gone"
  check needlessAfter(4) == 1, "only the second copy changed"
  for change in 5 .. 7: check needlessAfter(change) == 0, "one of them changed, way " & $change
  var m = initMemory()
  let a = m.block0(8)
  let b = m.block0(8)
  check m.startAlike(a.prov, b.prov), "both without a value"
  fine m.storeScalar(a, 8, 8, num(1)), "store"
  fine m.storeScalar(b, 8, 8, num(2)), "store"
  check not m.startAlike(a.prov, b.prov), "other values"
  fine m.storeScalar(b, 8, 8, Scalar(bits: 1'u64, prov: NoAlloc, init: false)), "store without a value"
  check not m.startAlike(a.prov, b.prov), "only one has a value"

proc testCountWord() =
  ## Only a block for the object of a `ref` has a count.
  var m = initMemory()
  markRefs m
  var word = 0'u64
  let plain = m.block0(16)
  m.nextIsRef = true
  let object0 = m.block0(16)
  for p in [plain, object0]: check m.tryStore8(p, num(3)), "store"
  check m.countWord(object0.prov, word) and word == 3'u64, "the count"
  check not m.countWord(plain.prov, word), "another block"

proc testWay() =
  ## A global refers to a block, and that one to another.
  var m = initMemory()
  let root = m.allocate(16, 8, Global, "root", pos(1))
  let a = m.block0(24, "a")
  let b = m.block0(8, "b")
  let c = m.block0(8, "c")
  fine m.storeScalar(root + 8, 8, 8, toScalar(a)), "store"
  fine m.storeScalar(a + 16, 8, 8, toScalar(b)), "store"
  let way = m.wayTo(@[root], b.prov)
  check way.len == 3 and way[0][0] == root.prov and way[0][1] == 8 and way[1][0] == a.prov and way[1][1] == 16 and
    way[2][0] == b.prov, "the way to b"
  check m.wayTo(@[root], c.prov).len == 0, "no way to c"
  check m.wayTo(@[c, root], c.prov).len == 1, "c is a root"

proc testTracked() =
  ## The history of the second heap block.
  var m = initMemory()
  trackBlock m, 2, -1
  let a = m.block0(16, "a")
  let v = m.variable(16)
  check m.event.kind == NoEvent, "another block"
  let b = m.block0(16, "b")
  check m.event.kind == Allocated, "allocated"
  check m.blockNumber(a.prov) == 1 and m.blockNumber(b.prov) == 2 and m.blockNumber(v.prov) == 0, "numbers"
  m.event.kind = NoEvent
  fine m.fillBytes(b, 16, 0'u8), "fill"
  fine m.storeScalar(b + 8, 8, 8, num(3'u64)), "store behind the first word"
  check m.event.kind == NoEvent, "no event"
  fine m.storeScalar(b, 8, 8, num(1'u64)), "store"
  check m.event.kind == Stored and m.event.old == 0'u64 and m.event.now == 1'u64, "old and new value"
  fine m.copyBytes(b, b + 8, 8), "copy"
  var s = num(0)
  fine m.loadScalar(b, 8, 8, s), "load"
  check s.bits == 3'u64, "copied"
  fails m.storeScalar(b + 16, 8, 8, s), OutOfBounds, "8-byte write at offset 16 of heap block b of 16 bytes"
  check m.blockOf(2) != NoAlloc, "live"
  fine m.release(b, HeapBlock, pos(1)), "free"
  check m.event.kind == Freed and m.blockOf(2) == NoAlloc, "freed"
  fails m.storeScalar(b, 8, 8, s), UseAfterFree, "8-byte write of released heap block b of 16 bytes"

proc testCallers() =
  var m = initMemory()
  var sites: seq[Site] = @[]
  for i in 0 .. 40: sites.add m.newSite("", pos(i))
  check m.onSameLine(sites[3], m.newSite("", pos(3))) and not m.onSameLine(sites[3], sites[4]), "the same line"
  let none = m.withCallers(sites[1], [NoSite, NoSite])
  check none == sites[1], "no callers"
  var first: seq[Site] = @[]
  for i in 1 .. 40:
    for k in 1 .. 40: first.add m.withCallers(sites[i], [sites[k], NoSite])
  var same = true
  for i in 1 .. 40:
    for k in 1 .. 40:
      if not (m.withCallers(sites[i], [sites[k], NoSite]) == first[40 * (i - 1) + k - 1]): same = false
  check same, "the same calls give the same site"
  check not (first[0] == first[40]), "another place with the same calls"
  check not m.onSameLine(m.newSite("", SrcPos(file: "a1", line: 2'i32, col: 1'i32)),
                         m.newSite("", SrcPos(file: "a", line: 12'i32, col: 1'i32))), "another file and line"
  let chain = m.withCallers(sites[5], [sites[6], sites[7]])
  check m.callersOf(chain).len == 2 and m.callersOf(chain)[0].line == 6'i32 and m.callersOf(sites[5]).len == 0, "the calls"
  let near = m.withCallers(sites[5], [sites[7], sites[7]])
  let far = m.withCallers(sites[5], [sites[6], Site((1'i32 shl 21) + 7'i32)])
  check far == sites[5] and not (far == near), "a number that would reach into the next one"
  let p = m.allocate(8, 8, HeapBlock, chain)
  let o = m.origins(p.prov)
  check o.len == 1 and o[0].pos.line == 5'i32 and o[0].callers.len == 2, "a block with callers"
  if o.len == 1 and o[0].callers.len == 2:
    check o[0].callers[0].line == 6'i32 and o[0].callers[1].line == 7'i32, "their order"

proc testOrigins() =
  ## Where bytes without a value began.
  var m = initMemory()
  proc nameAt(m: var Memory; p: Pointer; n: int): string = m.siteName(m.originAt(p, n))
  let a = m.block0(24, "a")
  let b = m.variable(24, "b")
  check nameAt(m, a, 8) == "a" and nameAt(m, b + 20, 4) == "b", "never written"
  fine m.copyBytes(b, a, 16), "copy"
  check nameAt(m, b, 8) == "a" and nameAt(m, b + 16, 8) == "b", "copied"
  let c = m.variable(24, "c")
  fine m.copyBytes(c, b, 24), "copy of a copy"
  check nameAt(m, c + 8, 8) == "a" and nameAt(m, c + 16, 8) == "b", "copied twice"
  check nameAt(m, c + 8, 8) == "a" and nameAt(m, c + 12, 8) == "", "two origins"
  fine m.copyBytes(c + 4, b + 16, 4), "copy of 4 bytes"
  check nameAt(m, c, 8) == "" and nameAt(m, c + 4, 4) == "", "two origins in one cell give no name"
  fine m.storeScalar(c, 8, 8, num(1'u64)), "store"
  fine m.copyBytes(c + 4, b + 16, 4), "copy into a written cell"
  check nameAt(m, c, 8) == "b", "one origin beside a value"
  fine m.storeScalar(c, 8, 8, toScalar(a)), "pointer"
  fine m.copyBytes(c + 4, b + 16, 4), "copy over half a pointer"
  fine m.storeScalar(c, 4, 4, num(1'u64)), "no pointer bytes left"
  check nameAt(m, c, 8) == "" or nameAt(m, c, 8) == "b", "never the number of the pointer"
  let d = m.variable(24, "d")
  fine m.copyBytes(d, a, 4), "copy to the start of a cell"
  check nameAt(m, d, 4) == "" and nameAt(m, d + 9, 1) == "d", "another origin behind it"
  fine m.copyBytes(d + 4, a + 4, 4), "copy to its end"
  fine m.fillBytes(d + 8, 16, 0'u8), "fill"
  fine m.copyBytes(d + 9, a, 1), "one byte beside values"
  fine m.copyBytes(d + 8, a, 1), "one in front of it"
  check nameAt(m, d + 8, 8) == "a", "the same origin behind it"
  # stores of values that are known in parts give the name themselves
  let site = m.siteOf(a.prov)
  let e = m.variable(24, "e")
  m.nameOrigin e, 8, site
  check nameAt(m, e, 8) == "a" and nameAt(m, e + 8, 8) == "e", "a cell gets a name"
  m.nameOrigin e, 8, NoSite
  check nameAt(m, e, 8) == "", "or none"
  m.nameOrigin e + 12, 8, site
  check nameAt(m, e + 12, 4) == "" and nameAt(m, e + 16, 4) == "", "other origins in both cells"
  fine m.fillBytes(e, 24, 0'u8), "fill"
  fine m.copyBytes(e + 18, b + 16, 1), "a byte of the second cell"
  m.nameOrigin e + 12, 8, site
  check nameAt(m, e + 8, 16) == "a", "two cells, the first has its values"
  fine m.copyBytes(e + 13, b + 16, 1), "a byte of the first cell"
  fine m.fillBytes(e + 16, 8, 0'u8), "fill the second one"
  m.nameOrigin e + 12, 8, site
  check nameAt(m, e + 8, 16) == "a", "two cells, the second has its values"
  m.nameOrigin e + 20, 8, site
  check nameAt(m, e + 8, 16) == "a", "bytes behind the end are left alone"
  let big = m.block0(4096, "big")
  let bigger = m.block0(8192, "bigger")
  fine m.copyBytes(bigger, big, 4096), "copy of a big block"
  check nameAt(m, big + 800, 8) == "big" and nameAt(m, bigger + 800, 8) == "big", "copied from a big block"
  check nameAt(m, bigger + 4088, 8) == "big", "all of it"
  check nameAt(m, bigger + 4096, 8) == "bigger", "the rest of the big block"
  let text = m.block0(512, "text")
  fine m.storeScalar(text, 8, 8, num(100)), "the length of a long string"
  m.stringLenChanged text, 27, 0
  fine m.copyBytes(b, text + 96, 16), "copy of whole cells"
  check nameAt(m, b, 8) == "text" and nameAt(m, b + 8, 8) == "text", "from a big block of which 128 bytes are used"
  fine m.copyBytes(a, bigger + 8, 8), "from big to small"
  check nameAt(m, a, 8) == "big", "small copy from a big block"
  fine m.copyBytes(b, big + 3, 24), "unaligned"
  check nameAt(m, b, 8) == "big" and nameAt(m, b + 16, 8) == "big", "unaligned copy"
  let mixed = m.variable(24, "mixed")
  fine m.copyBytes(mixed + 1, big + 3, 9), "unaligned"
  check nameAt(m, mixed + 1, 7) == "", "a cell with bytes of two origins gives no name"
  fine m.release(big, HeapBlock, pos(1)), "free"
  check nameAt(m, bigger + 800, 8) == "big", "the origin is gone, its name is not"

proc testTrackedPlace() =
  var m = initMemory()
  trackBlock m, 1, 8
  let a = m.block0(24, "a")
  let v = m.variable(16)
  check m.event.kind == NoEvent, "no history"
  fine m.storeScalar(a, 8, 8, num(1'u64)), "in front"
  fine m.storeScalar(a + 9, 1, 1, num(1'u64)), "behind"
  check m.event.kind == NoEvent, "another place"
  fine m.storeScalar(a + 8, 4, 4, num(7'u64)), "store"
  check m.event.kind == Written and m.event.value.bits == 7'u64 and m.event.id == a.prov, "written"
  m.event.kind = NoEvent
  fine m.fillBytes(v, 16, 0'u8), "variable"
  check m.event.kind == NoEvent, "not tracked"
  fine m.copyBytes(a + 4, v, 12), "copy"
  check m.event.kind == Copied and m.event.source.address == v.address + 4'u64, "copied"
  m.event.kind = NoEvent
  m.track v
  check m.trackedVars.len == 1, "a variable"
  m.trackOffset = 0
  fine m.fillBytes(v, 16, 0'u8), "fill"
  check m.event.kind == Written and m.event.id == v.prov, "variable written"
  m.event.kind = NoEvent
  fine m.storeScalar(v, 8, 8, num(4'u64)), "store"
  check m.event.kind == Written and m.event.value.bits == 4'u64, "stored at its start"
  let site = m.newSite("twice", pos(2))
  for i in 0 ..< 2: m.track m.allocate(8, 8, StackVar, site)
  check m.trackedVars.len == 2 and m.siteName(m.trackedVars[1]) == "twice", "two variables from one place count once"
  m.event.kind = NoEvent
  fine m.release(a, HeapBlock, pos(1)), "free"
  check m.event.kind == NoEvent, "a free is no write"
  var other = initMemory()       # without `trackBlock` a variable has the history of a block
  let w = other.variable(8)
  fine other.storeScalar(w, 8, 8, num(1'u64)), "store"
  other.track w
  fine other.storeScalar(w, 8, 8, num(2'u64)), "store"
  check other.event.kind == Stored and other.event.old == 1'u64 and other.event.now == 2'u64, "no place was chosen"

proc testLeaks() =
  var m = initMemory()
  let g = m.allocate(24, 8, Global, "g", pos(1))
  let a = m.block0(16, "a")
  let v = m.variable(8)
  let b = m.block0(16, "b")
  let lost = m.block0(16, "lost")
  let lost2 = m.block0(16, "lost2")
  let freed = m.block0(8, "freed")
  fine m.storeScalar(g + 13, 8, 1, toScalar(a)), "unaligned root"
  fine m.storeScalar(a + 8, 8, 8, toScalar(v)), "heap to variable"
  fine m.storeScalar(v, 8, 8, toScalar(b + 5)), "interior pointer"
  fine m.storeScalar(b, 8, 8, toScalar(a)), "cycle"
  fine m.storeScalar(lost, 8, 8, toScalar(lost2)), "lost chain"
  fine m.storeScalar(lost2, 8, 8, toScalar(lost)), "lost cycle"
  fine m.release(freed, HeapBlock, pos(2)), "free"
  check m.leaks(@[g]) == @[lost.prov, lost2.prov], "unreachable"
  check m.leaks(@[g, lost2 + 16]).len == 0, "a pointer past the end is a root too"
  check m.leaks(@[nilPointer()]).len == 4, "no roots"
  fine m.storeScalar(g + 13, 1, 1, num(0)), "damage the only pointer"
  check m.leaks(@[g]).len == 4, "a damaged pointer keeps nothing alive"

proc testPointersFrom() =
  var m = initMemory()
  let v = m.variable(16, "v")
  let w = m.variable(8, "w")
  let b = m.block0(8, "b")
  fine m.storeScalar(v + 8, 8, 8, toScalar(w)), "store"
  fine m.storeScalar(w, 8, 8, toScalar(b)), "store"
  fine m.storeScalar(b, 8, 8, toScalar(v)), "store"
  check m.pointersFrom(@[v]) == @[v, w, b], "through variables, not through the block"
  check m.pointersFrom(@[b]) == @[b], "a block"

proc testLeaksAtAnyOffset() =
  ## A block can hold pointers at any offset, with one id per cell and with one id per byte.
  var m = initMemory()
  let first = m.block0(8)
  let second = m.block0(8)
  for off in 0 .. 24:
    let holder = m.variable(32)
    fine m.storeScalar(holder + off, 8, 1, toScalar(first)), "store"
    check m.leaks(@[holder]) == @[second.prov], "pointer at offset " & $off
    fine m.storeScalar(holder + off, 1, 1, num(0)), "break it"
    check m.leaks(@[holder]) == @[first.prov, second.prov], "broken pointer at offset " & $off
  for off in 1 .. 12:
    let holder = m.variable(32)
    fine m.storeScalar(holder + off, 8, 1, toScalar(first)), "store"
    fine m.storeScalar(holder + off + 4, 8, 1, toScalar(second)), "store over its half"
    check m.leaks(@[holder]) == @[first.prov], "one id per byte, offset " & $off
    fine m.storeScalar(holder + 24, 8, 8, toScalar(first)), "store"
    check m.leaks(@[holder]).len == 0, "a second pointer, offset " & $off
  # two halves of a pointer with a number between them, all with one id per cell
  let halves = m.variable(32)
  for off in [4, 16]: fine m.storeScalar(halves + off, 8, 1, toScalar(first)), "store"
  fine m.storeScalar(halves + 8, 8, 8, num(0)), "a number after the first half"
  fine m.storeScalar(halves + 20, 4, 4, num(0)), "a number after the second half"
  check m.leaks(@[halves]) == @[first.prov, second.prov], "two halves are no pointer"

proc sameByte(m: var Memory; p: Pointer; data: uint8; init: bool; prov: AllocId): bool =
  var s = num(0)
  let f = m.loadScalar(p, 1, 1, s)
  not f.failed and s.bits == uint64(data) and s.init == init and s.prov == prov

proc testModel() =
  ## Random stores, copies, fills and blobs, compared with plain arrays of bytes.
  const Size = 61
  var seed = 12345'u64
  var m = initMemory()
  var bufs: array[2, Pointer] = [nilPointer(), nilPointer()]
  var bytes = [newSeq[uint8](Size), newSeq[uint8](Size)]
  var inits = [newSeq[bool](Size), newSeq[bool](Size)]
  var provs = [newSeq[AllocId](Size), newSeq[AllocId](Size)]
  let targets = [m.block0(8), m.block0(8), m.block0(8)]
  proc next(seed: var uint64; n: int): int =
    seed = seed * 6364136223846793005'u64 + 1442695040888963407'u64
    int((seed shr 33) mod uint64(n))
  for step in 0 ..< 60000:
    if step mod 40 == 0:
      # new buffers, so that both ways to keep the ids are used
      for i in 0 ..< 2:
        if step > 0: fine m.release(bufs[i], HeapBlock, pos(1)), "free"
        bufs[i] = m.block0(Size)
        for k in 0 ..< Size:
          bytes[i][k] = 0'u8
          inits[i][k] = false
          provs[i][k] = NoAlloc
    let d = next(seed, 2)
    let s = next(seed, 2)
    case next(seed, 4)
    of 0:
      let size = 1 + next(seed, 8)
      let at = next(seed, Size - size + 1)
      var v = toScalar(targets[next(seed, 3)])
      if next(seed, 3) == 0: v.prov = NoAlloc
      v.init = next(seed, 5) != 0
      fine m.storeScalar(bufs[d] + at, size, 1, v), "store"
      for k in 0 ..< size:
        bytes[d][at + k] = uint8((v.bits shr uint64(8 * k)) and 0xff'u64)
        inits[d][at + k] = v.init
        provs[d][at + k] = v.prov
    of 1:
      let size = 1 + next(seed, Size)
      let to = next(seed, Size - size + 1)
      let start = next(seed, Size - size + 1)
      fine m.copyBytes(bufs[d] + to, bufs[s] + start, size), "copy"
      let b0 = bytes[s]
      let i0 = inits[s]
      let p0 = provs[s]
      for k in 0 ..< size:
        bytes[d][to + k] = b0[start + k]
        inits[d][to + k] = i0[start + k]
        provs[d][to + k] = p0[start + k]
    of 2:
      let size = 1 + next(seed, 12)
      let at = next(seed, Size - size + 1)
      fine m.fillBytes(bufs[d] + at, size, uint8(step and 255)), "fill"
      for k in 0 ..< size:
        bytes[d][at + k] = uint8(step and 255)
        inits[d][at + k] = true
        provs[d][at + k] = NoAlloc
    else:
      let size = 1 + next(seed, Size)
      let to = next(seed, Size - size + 1)
      let start = next(seed, Size - size + 1)
      var copy = nilPointer()
      fine m.allocateCopy(bufs[s] + start, size, 1, m.newSite("copy", pos(1)), copy), "a copy as a new variable"
      var same = true
      for k in 0 ..< size:
        if not sameByte(m, copy + k, bytes[s][start + k], inits[s][start + k], provs[s][start + k]): same = false
      check same, "contents of the copy"
      let b0 = bytes[s]
      let i0 = inits[s]
      let p0 = provs[s]
      fine m.copyBytes(bufs[d] + to, copy, size), "back from the copy"
      fine m.release(copy, StackVar, pos(1)), "end of the copy"
      for k in 0 ..< size:
        bytes[d][to + k] = b0[start + k]
        inits[d][to + k] = i0[start + k]
        provs[d][to + k] = p0[start + k]
    var same = true
    for i in 0 ..< 2:
      for k in 0 ..< Size:
        if not sameByte(m, bufs[i] + k, bytes[i][k], inits[i][k], provs[i][k]): same = false
      # a load of 8 bytes against its bytes
      let at = next(seed, Size - 7)
      var v = num(0)
      fine m.loadScalar(bufs[i] + at, 8, 1, v), "load"
      var init = true
      var prov = provs[i][at]
      for k in 0 ..< 8:
        if uint8((v.bits shr uint64(8 * k)) and 0xff'u64) != bytes[i][at + k]: same = false
        if not inits[i][at + k]: init = false
        if provs[i][at + k] != prov: prov = NoAlloc
      if v.init != init or v.prov != prov: same = false
    check same, "model differs after step " & $step
    if not same: return

proc testPlaces() =
  ## Two seeds must find an access that needs twice the alignment of its block, whatever the offset.
  for align in [1, 2, 4, 8, 16]:
    var even = initMemory(0)
    var odd = initMemory(7)
    for size in 0 .. 40:
      let a = even.allocate(size, align, StackVar, "a", pos(1)).address mod uint64(2 * align)
      let b = odd.allocate(size, align, StackVar, "b", pos(1)).address mod uint64(2 * align)
      check a == uint64(align) and b == 0'u64, "places for alignment " & $align

proc testCapacity() =
  ## The room behind the length of a `seq` or a long `string`.
  var m = initMemory()
  var s = num(0)
  var size = 0
  let header = m.variable(16, "s")
  let buffer = m.block0(64, "buffer")
  for i in 0 ..< 8: fine m.storeScalar(buffer + 8 * i, 8, 8, num(uint64(i))), "fill"
  fine m.storeScalar(header + 8, 8, 8, Scalar(bits: buffer.address, prov: buffer.prov, init: true)), "data"
  fine m.storeScalar(header, 8, 8, num(3)), "len"
  m.seqLenChanged header, 8
  fine m.loadScalar(buffer + 16, 8, 8, s), "the last item"
  const Rest = " of heap block buffer of 64 bytes. Its seq or string uses 24 bytes, the rest is unused capacity"
  fails m.loadScalar(buffer + 24, 8, 8, s), OutOfBounds, "8-byte read at offset 24" & Rest
  fails m.storeScalar(buffer + 56, 8, 8, num(1)), OutOfBounds, "8-byte write at offset 56" & Rest
  fails m.storeScalar(buffer + 20, 8, 1, num(1)), OutOfBounds, "8-byte write at offset 20" & Rest
  fails m.fillBytes(buffer, 25, 0'u8), OutOfBounds, "25-byte write at offset 0" & Rest
  fails m.copyBytes(header, buffer + 24, 8), OutOfBounds, "8-byte read at offset 24" & Rest
  fails m.checkRead(buffer + 63, 1), OutOfBounds, "1-byte read at offset 63" & Rest
  fails m.loadScalar(buffer + 64, 8, 8, s), OutOfBounds, "8-byte read at offset 64 of heap block buffer of 64 bytes"
  check m.title(buffer.prov) == "heap block buffer of 64 bytes", "the title has the whole size"

  fine m.blockSize(buffer, size), "size query"
  check size == 64, "the whole size"
  fine m.loadScalar(buffer + 56, 8, 8, s), "the library asked for the size and may write the next item"
  check s.bits == 7'u64, "the room kept its bytes"
  fine m.storeScalar(header, 8, 8, num(0)), "empty"
  m.seqLenChanged header, 8
  fails m.loadScalar(buffer, 1, 1, s), OutOfBounds,
    "1-byte read at offset 0 of heap block buffer of 64 bytes. Its seq or string uses 0 bytes, the rest is unused capacity"
  fine m.storeScalar(header, 8, 8, num(9)), "a length that the block cannot hold"
  m.seqLenChanged header, 8
  fine m.loadScalar(buffer + 56, 8, 8, s), "nothing is limited then"
  fine m.release(buffer, HeapBlock, pos(3)), "free"
  fails m.loadScalar(buffer, 8, 8, s), UseAfterFree, "8-byte read of released heap block buffer of 64 bytes"

  # not the start of a heap block: nothing happens
  let other = m.block0(32, "other")
  fine m.storeScalar(header + 8, 8, 8, Scalar(bits: other.address + 8'u64, prov: other.prov, init: true)), "inside"
  fine m.storeScalar(header, 8, 8, num(1)), "len"
  m.seqLenChanged header, 8
  fine m.storeScalar(other + 24, 8, 8, num(1)), "a pointer into a block limits nothing"
  fine m.storeScalar(header + 8, 8, 8, Scalar(bits: header.address, prov: header.prov, init: true)), "a variable"
  m.seqLenChanged header, 8
  fine m.loadScalar(header + 8, 8, 8, s), "a variable is never limited"

  # a long string: length, count, capacity, characters
  let text = m.block0(24 + 40, "text")
  fine m.fillBytes(text, 64, 65'u8), "characters"
  fine m.storeScalar(text, 8, 8, num(20)), "fullLen"
  m.stringLenChanged text, 24, 7
  fine m.loadScalar(text + 24 + 20, 1, 1, s), "the place of the zero behind the characters"
  fails m.loadScalar(text + 24 + 21, 1, 1, s), OutOfBounds,
    "1-byte read at offset 45 of heap block text of 64 bytes. Its seq or string uses 45 bytes, the rest is unused capacity"
  fine m.storeScalar(text, 8, 8, num(2)), "shorter"
  m.stringLenChanged text, 24, 7
  fine m.loadScalar(text + 24 + 6, 1, 1, s), "the first characters are always read"
  fails m.loadScalar(text + 24 + 7, 1, 1, s), OutOfBounds,
    "1-byte read at offset 31 of heap block text of 64 bytes. Its seq or string uses 31 bytes, the rest is unused capacity"
  fine m.storeScalar(text, 8, 8, num(40)), "full"
  m.stringLenChanged text, 24, 7
  fine m.loadScalar(text + 63, 1, 1, s), "all of it"

  # a block with two pointers in one cell keeps an id for each byte behind all cells
  let mixed = m.block0(32, "mixed")
  fine m.fillBytes(mixed, 32, 0'u8), "zero"
  fine m.storeScalar(header + 8, 8, 8, Scalar(bits: mixed.address, prov: mixed.prov, init: true)), "data"
  fine m.storeScalar(header, 8, 8, num(2)), "len"
  m.seqLenChanged header, 8
  fine m.storeScalar(mixed, 8, 8, Scalar(bits: other.address, prov: other.prov, init: true)), "a pointer"
  fine m.storeScalar(mixed + 4, 8, 1, Scalar(bits: text.address, prov: text.prov, init: true)), "another one over it"
  fine m.loadScalar(mixed + 24, 8, 8, s), "such a block is not limited"
  m.seqLenChanged header, 8
  fine m.loadScalar(mixed + 24, 8, 8, s), "and stays so"
  fine m.loadScalar(mixed + 4, 8, 1, s), "the pointer"
  check s.prov == text.prov and s.bits == text.address, "the pointer is whole"

proc withParts(): Memory =
  result = initMemory()
  start result.parts
  result.hasAliases = true

proc testParts() =
  ## The bounds of an array of 16 bytes in an object of 32 bytes.
  var m = withParts()
  var s = num(0)
  let name = m.newSite("list", pos(3))
  let x = m.block0(32, "x")
  let p = m.arrayPart(x + 8, 16, 24, false, name)
  check p.address == x.address + 8'u64 and p.prov != x.prov, "an id of its own"
  check m.settled(p).prov == x.prov and m.realId(p.prov) == x.prov, "the block behind it"
  check m.arrayPart(x + 8, 16, 24, false, name) == p, "the same array again"
  check m.arrayPart(x, 32, 32, false, name) == x, "an array that is the whole block"
  check m.arrayPart(x + 24, 16, 16, false, name) == x + 24, "an array that is not in the block"
  check m.arrayPart(x + 8, 8, 16, true, name) == x + 8, "the last array of an object in a larger block"
  fine m.storeScalar(p, 8, 8, num(1'u64)), "first"
  fine m.storeScalar(p + 8, 8, 8, num(2'u64)), "last"
  fails m.storeScalar(p + 16, 8, 8, num(3'u64)), OutOfBounds,
    "8-byte write at offset 16 of array list of 16 bytes in heap block x of 32 bytes"
  fails m.loadScalar(p + 12, 8, 4, s), OutOfBounds,
    "8-byte read at offset 12 of array list of 16 bytes in heap block x of 32 bytes"
  fails m.loadScalar(p + -8, 8, 8, s), OutOfBounds,
    "8-byte read at offset -8 of array list of 16 bytes in heap block x of 32 bytes"
  fails m.loadScalar(p + 24, 8, 8, s), OutOfBounds, "8-byte read at offset 32 of heap block x of 32 bytes"
  fine m.loadScalar(p + 16 + -8, 8, 8, s), "one past the end and back"
  check s.bits == 2'u64, "the value"
  fine m.fillBytes(p, 24, 0'u8), "the rest of the object"
  fails m.fillBytes(p, 20, 0'u8), OutOfBounds,
    "20-byte write at offset 0 of array list of 16 bytes in heap block x of 32 bytes"
  check m.asObject(p, 16).prov == p.prov, "a cast to an object that fits in"
  check m.asObject(p, 17).prov == x.prov, "a cast to a larger one"
  check m.asObject(p + 16, 0).prov == p.prov, "an empty one at the end"
  fine m.fillBytes(p + 17, 0, 1'u8), "nothing written"
  fails m.loadScalar(p + 17, 1, 1, s), OutOfBounds,
    "1-byte read at offset 17 of array list of 16 bytes in heap block x of 32 bytes"
  fails m.loadScalar(Pointer(address: 0'u64, prov: p.prov), 1, 1, s), NullAccess, "1-byte read through a nil pointer"
  fine m.storeScalar(x, 8, 8, toScalar(p)), "store the pointer"
  fine m.loadScalar(x, 8, 8, s), "load it"
  check toPointer(s) == p, "the bounds stay in memory"
  check m.leaks(@[p]).len == 0, "the id of an array keeps the block alive"
  check m.leaks(@[nilPointer()]) == @[x.prov], "a lost block"
  fine m.release(m.arrayPart(x, 8, 32, false, name), HeapBlock, pos(4)), "free through its first field"
  check m.loadScalar(p, 8, 8, s).kind == UseAfterFree, "a released block"
  check m.arrayPart(x + 8, 4, 24, false, name) == x + 8, "an array in a released block"
  let next = m.block0(8, "next")
  fails m.loadScalar(Pointer(address: 5000'u64, prov: AllocId(int32(next.prov) + 1)), 1, 1, s), InvalidPointer,
    "1-byte read at address 5000, which is not a pointer to anything"
  let two = m.block0(64, "two")
  fails m.fillBytes(m.arrayPart(two + 8, 16, 24, false, name) + 8, 24, 0'u8), OutOfBounds,
    "24-byte write at offset 8 of array list of 16 bytes in heap block two of 64 bytes"
  # a store of 8 bytes at the start of an array of 4, only some of the bytes have a value
  let small = m.arrayPart(two + 8, 4, 24, false, name)
  fine m.storeParts(small, 8, 8, num(0x0807060504030201'u64), 0xf0'u64), "store the half that has a value"
  fine m.loadScalar(two + 12, 4, 4, s), "load it"
  check s.init and s.bits == 0x08070605'u64, "behind the array"
  fine m.loadScalar(two + 8, 4, 4, s), "load the other half"
  check not s.init, "no value"
  let code = m.allocate(8, 8, ProcAddr, "work", pos(3))
  check m.arrayPart(code, 0, 8, false, name) == code, "a proc has no arrays"

proc testPartIds() =
  ## An id is used again when no pointer has it, and not before.
  var m = withParts()
  var s = num(0)
  let name = m.newSite("list", pos(3))
  let keeper = m.block0(8, "keeper")
  let x = m.block0(1 shl 20, "x")
  let kept = m.arrayPart(x, 16, 32, false, name)
  let inRegister = m.arrayPart(x + 32, 16, 32, false, name)
  fine m.storeScalar(keeper, 8, 8, toScalar(kept)), "store"
  var highest = 0
  for i in 2 ..< 30000:
    if m.parts.wantsFree: m.forgetIds @[inRegister]
    let p = m.arrayPart(x + 32 * i, 16, 32, false, name)
    check p.prov != kept.prov and p.prov != inRegister.prov, "an id in use"
    highest = max(highest, int(p.prov))
  check highest < 20000, "ids are used again: " & $highest
  fine m.loadScalar(keeper, 8, 8, s), "load"
  check m.loadScalar(toPointer(s) + 16, 8, 8, s).kind == OutOfBounds, "the stored pointer has its bounds"
  check m.loadScalar(inRegister + 16, 8, 8, s).kind == OutOfBounds, "and the other one"

proc testLastNumber() =
  ## The numbers of the blocks end at the largest `int32`, the count goes on.
  var m = initMemory()
  m.heapBlocks = int(high(int32)) - 2
  let a = m.block0(8)
  let b = m.block0(8)
  let c = m.block0(8)
  check m.blockNumber(a.prov) == 2147483646 and m.ownNumber(a.prov) == 2147483646, "the last block with its own number"
  check m.blockNumber(b.prov) == 2147483647 and m.blockNumber(c.prov) == 2147483647, "the numbers do not wrap around"
  check m.ownNumber(b.prov) == 0 and m.ownNumber(c.prov) == 0, "a shared number is no name"
  check m.heapBlocks == 2147483648, "all blocks are counted"
  check m.leaks(@[]).len == 3, "leaks"

const
  ReadsOld = "parameter a is read after a write to its location that did not go through a"
  WritesOver = "this write to parameter a discards one that did not go through a"

proc withLoans(): Memory =
  result = initMemory()
  result.loans.on = true
  result.hasAliases = true

proc lent(m: var Memory; p: Pointer; size: int; kind = VarLoan): Pointer = m.lend(p, size, kind, m.newSite("a", pos(4)))
proc finish(m: var Memory; a: Pointer) = fine m.release(a, StackVar, pos(5)), "the end of a call"

proc number8(m: var Memory; p: Pointer; value: uint64) =
  fine m.storeScalar(p, 8, 8, num(value)), "store a number"

proc testLoans() =
  ## Writes that go through a parameter and past it.
  var m = withLoans()
  var s = num(0)
  let x = m.variable(24, "x")
  fine m.fillBytes(x, 24, 0'u8), "fill"
  let a = m.lent(x, 16)
  check a.address == x.address and a.prov != x.prov and m.settled(a) == x and m.isLent(a.prov), "an id of its own"
  number8 m, a, 1
  number8 m, x + 16, 2
  fine m.loadScalar(a, 8, 8, s), "nothing has changed the location"
  check s.bits == 1'u64 and m.loans.intruded.len == 0, "the value"
  number8 m, x, 1
  fine m.loadScalar(a, 8, 8, s), "the same value is no change"
  number8 m, x, 2
  check m.event.kind == Intruded and m.loans.intruded == @[0], "a write from outside"
  fails m.loadScalar(a, 8, 8, s), ChangedParam, ReadsOld
  fine m.loadScalar(a, 8, 8, s), "reported once"
  number8 m, x, 3
  fails m.storeScalar(a, 8, 8, num(4)), ChangedParam, WritesOver
  number8 m, x, 5
  number8 m, x, 6
  fine m.loadScalar(a + 8, 8, 8, s), "other bytes"
  fine m.loadScalar(a + 1, 1, 1, s), "a byte that is the same in all these numbers"
  fails m.loadScalar(a, 1, 1, s), ChangedParam, ReadsOld
  # one byte of a larger write has a new value
  number8 m, a, 0
  number8 m, x, 0x05000000
  fine m.loadScalar(a + 2, 1, 1, s), "the byte before it"
  fails m.loadScalar(a + 3, 1, 1, s), ChangedParam, ReadsOld
  let other = m.variable(16, "other")
  fine m.fillBytes(other, 16, 0'u8), "fill"
  fine m.storeScalar(other + 8, 1, 1, num(9)), "store"
  number8 m, a, 0
  number8 m, a + 8, 0
  fine m.copyBytes(x, other, 16), "a copy that changes the byte at 8"
  fine m.loadScalar(a + 9, 1, 1, s), "the byte behind it"
  fails m.loadScalar(a + 8, 1, 1, s), ChangedParam, ReadsOld
  fine m.fillBytes(x, 16, 7'u8), "fill from outside"
  fails m.copyBytes(other, a, 16), ChangedParam, ReadsOld
  fine m.storeScalar(x, 1, 1, unset()), "the value is gone"
  fails m.checkRead(a, 1), ChangedParam, ReadsOld
  # errors of the access itself
  fails m.loadScalar(a + 24, 8, 8, s), OutOfBounds, "8-byte read at offset 24 of variable x of 24 bytes"
  fails m.loadScalar(a + (1 shl 40), 8, 8, s), OutOfBounds, "8-byte read at offset " & $(1 shl 40) & " of variable x of 24 bytes"
  fails m.checkRead(a + 20, 8), OutOfBounds, "8-byte read at offset 20 of variable x of 24 bytes"
  fails m.storeScalar(a + 24, 8, 8, num(0)), OutOfBounds, "8-byte write at offset 24 of variable x of 24 bytes"
  # another thread, `races.nim` has to look at it
  number8 m, a, 0
  m.loans.thread = 1'i32
  number8 m, x, 9
  m.loans.thread = 0'i32
  fine m.loadScalar(a, 8, 8, s), "another thread"
  check not m.tryStore(x, 8, 8, num(1)), "the fast way is closed"
  finish m, a
  check m.tryStore(x, 8, 8, num(1)), "and open again"
  let v = m.lent(x + 1, 3, ValueLoan)
  check v.prov != x.prov, "at an odd address"
  fine m.loadScalar(v, 1, 1, s), "load"
  fine m.storeScalar(x + 1, 1, 1, num(77)), "store"
  fails m.loadScalar(v, 1, 1, s), ChangedParam, "parameter a is read after its value has changed, and it is not var"

proc testLoansOfLoans() =
  ## Arguments that come from a parameter, active or not.
  var m = withLoans()
  var s = num(0)
  let x = m.variable(32, "x")
  fine m.fillBytes(x, 32, 0'u8), "fill"
  let a = m.lent(x, 16)
  check m.lent(a, 16) == a, "the same loan"
  check m.lent(a, 16, ValueLoan).prov != a.prov, "another kind"
  let inner = m.lent(a + 8, 8)
  check inner.prov != a.prov, "a field"
  number8 m, inner, 1
  fine m.loadScalar(a + 8, 8, 8, s), "a write by the inner call"
  number8 m, a + 8, 2
  fails m.loadScalar(inner, 8, 8, s), ChangedParam, ReadsOld
  finish m, inner

  let b = m.lent(x + 16, 8)
  let c = m.lent(x + 16, 8)
  number8 m, b, 1
  fails m.loadScalar(c, 8, 8, s), ChangedParam, ReadsOld   # two parameters with one location
  finish m, b
  number8 m, b, 2
  fails m.loadScalar(c, 8, 8, s), ChangedParam, ReadsOld   # `b` has ended after `c` began
  let d = m.lent(x + 16, 8)
  number8 m, b, 3
  fine m.loadScalar(d, 8, 8, s), "`b` had ended before, the parameter may come from it"
  let e = m.lent(b, 8)
  number8 m, e, 4
  fine m.loadScalar(d, 8, 8, s), "the same for a loan of `b`"
  number8 m, x + 16, 5
  fails m.loadScalar(d, 8, 8, s), ChangedParam, ReadsOld

proc testLeadingBack() =
  ## Memory that the location refers to has a pointer to its allocation, so a write past the parameter can be right.
  var s = num(0)
  for way in 0 .. 9:
    var m = withLoans()
    let list = m.block0(32, "list")
    let first = m.block0(24, "first")
    let last = m.block0(24, "last")
    let zeros = m.variable(32, "zeros")
    for p in [first, last, zeros]: fine m.fillBytes(p, 24, 0'u8), "fill"
    fine m.fillBytes(list, 32, 1'u8), "fill"
    fine m.storeScalar(first + 8, 8, 8, toScalar(last)), "store"
    fine m.storeScalar(last + 16, 8, 8, toScalar(list + 24)), "store"
    # where the pointer to `first` is, the size of the location at 8, the size of the write from outside at 8
    let at = [8, 16, 0, 24, 16, 24, 16, 16, 8, 16][way]
    fine m.storeScalar(list + at, 8, 8, toScalar(first)), "store"
    let a = m.lent(list + 8, 16)
    case way
    of 0, 4: fine m.copyBytes(list + 8, zeros, 16), "the write takes the pointer away"
    of 1, 2, 3: number8 m, list + (if at == 8: 16 else: 8), 0
    of 5: fine m.fillBytes(list + 8, 24, 0'u8), "the pointer was behind the location"
    of 6:
      fine m.release(last, HeapBlock, pos(1)), "free"
      number8 m, list + 8, 0
    of 7:
      fine m.storeScalar(last + 20, 1, 1, num(1)), "damage"
      number8 m, list + 8, 0
    of 8:
      fine m.storeScalar(a + 8, 8, 8, toScalar(list)), "store"
      fine m.loadScalar(a + 8, 8, 8, s), "the parameter reads a pointer to the list"
      number8 m, a + 8, 0
      number8 m, a, 0
      number8 m, list + 8, 5
    else:
      fine m.storeScalar(a, 8, 8, toScalar(first)), "store"
      fine m.loadScalar(a, 8, 8, s), "a pointer to something else"
      fine m.fillBytes(a, 16, 0'u8), "clear"
      number8 m, list + 8, 5
    let f = m.loadScalar(a, 8, 8, s)
    if way in [0, 1, 4, 8]: fine f, "a write by a pointer in the list, way " & $way
    else: fails f, ChangedParam, ReadsOld

proc testLoanIds() =
  ## The id of a loan is used again when no pointer has it, no loan came from it and it has ended.
  var m = withLoans()
  start m.parts
  var s = num(0)
  let x = m.variable(64, "x")
  fine m.fillBytes(x, 64, 0'u8), "fill"
  let name = m.newSite("list", pos(3))
  let first = m.lent(x + 56, 8)          # still active, no pointer has it
  let a = m.lent(x, 48)                  # `d` came from these three
  let b = m.lent(a, 40)
  let c = m.lent(b, 32)
  let d = m.lent(c, 24)                  # in a register
  let e = m.lent(x + 8, 8)               # in memory
  let f = m.lent(x + 16, 8)              # in memory with an id for each byte
  let g = m.lent(x + 24, 8)              # behind the id of an array
  let h = m.lent(x + 32, 8)              # only in a released block
  let part = m.arrayPart(g, 4, 8, false, name)
  check part.prov != g.prov, "an array"
  let holder = m.block0(24, "holder")
  let packed = m.block0(24, "packed")
  let gone = m.block0(24, "gone")
  fine m.storeScalar(holder + 8, 8, 8, toScalar(e)), "store"
  fine m.storeScalar(packed, 8, 8, toScalar(x)), "store"
  fine m.storeScalar(packed + 4, 8, 1, toScalar(f)), "store over its half"
  fine m.storeScalar(gone + 8, 8, 8, toScalar(h)), "store"
  fine m.release(gone, HeapBlock, pos(1)), "free"
  for p in [d, c, b, e, f, g, h]: finish m, p
  m.forgetIds @[d, part]
  let y = m.variable(8, "y")
  number8 m, y, 6
  let again = m.lent(y, 8)
  check again.prov == h.prov, "the id that nothing has"
  for i in 0 ..< 10:
    let p = m.lent(y, 8)
    check p.prov notin [first.prov, a.prov, b.prov, c.prov, d.prov, e.prov, f.prov, g.prov, h.prov], "an id in use"
  number8 m, x + 32, 3
  fine m.loadScalar(h, 8, 8, s), "a pointer from before that only lengi has"
  check s.bits == 3'u64, "goes by its address"
  fine m.loadScalar(again, 8, 8, s), "the new one"
  check s.bits == 6'u64, "goes to the new location"

testAccess()
testLoans()
testLoansOfLoans()
testLeadingBack()
testLoanIds()
testOldAddresses()
when not defined(macosx): testBigBlocks()     # its `calloc` writes zeros into every byte of a block that it uses again
testCostsOfPlaces()
testCountWord()
testPointersFrom()
testParts()
testPartIds()
testPlaces()
testRelease()
testOldIds()
testOldBlocks()
testLastNumber()
testLoad8()
testFastCopy()
testFreeze()
testUninit()
testPointers()
testAnyAlloc()
testTracked()
testCosts()
testRefCount()
testCopies()
testWay()
testCallers()
testTrackedPlace()
testOrigins()
testLeaks()
testLeaksAtAnyOffset()
testCapacity()
testModel()
echo checks, " checks, ", errors, " failed"
if errors > 0: quit 1
