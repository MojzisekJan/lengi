# Lengths of seqs and strings that change in every way, with pointers that stay inside of them.
import std/syncio

type Res = object
  id: int
  name: string

proc `=wasMoved`(r: var Res) =
  r.id = 0

proc `=destroy`(r: Res) =
  if r.id != 0: echo "close ", r.id
  `=destroy`(r.name)

proc strlen(s: cstring): csize_t {.importc, header: "<string.h>".}

proc take(s: sink seq[int]): int =
  result = s.len

proc sum(s: seq[int]): int =
  result = 0
  if s.len > 0:
    let p = cast[ptr UncheckedArray[int]](addr s[0])
    for i in 0 ..< s.len: result += p[i]

proc moves =
  var a = @[1, 2, 3, 4]
  var all: seq[seq[int]] = @[]
  for round in 0 ..< 3:
    a.add round
    let b = move a
    echo b[b.len - 1], " ", sum(b)
    all.add b
    a = @[round]
    echo take(move a)
    a = @[7, 8]
  var x = @[1, 2, 3]
  var y = ensureMove x
  x = @[9]
  swap x, y
  echo x[2], y[0], all[1][2], sum(all[2])

proc lengths =
  var s = newSeqOfCap[int](8)
  for i in 0 ..< 5: s.add i
  discard s.pop()
  s.setLen 2
  s.setLen 6            # the new items are zero
  echo sum(s)
  s.shrink 0
  s.add 5
  s.add 6
  s.del 0
  s.add 7
  s.delete 0
  echo sum(s), " ", s.len
  for i in 0 ..< 100: s.add i
  s.setLen 3
  var t = s             # a copy into a new buffer
  t.add 1
  s = t                 # and into the old one, which is large enough
  echo sum(s), " ", sum(t)
  var u = newSeqUninit[int](3)
  let p = cast[ptr UncheckedArray[int]](addr u[0])
  for i in 0 ..< 3: p[i] = i
  u.growUnsafe 3
  echo sum(u)
  var both = s & u
  both = both & 4
  echo sum(both), " ", both.len

proc objects =
  var s: seq[Res] = @[]
  for i in 1 .. 5: s.add Res(id: i, name: "name " & $i)
  let first = addr s[0]
  s.shrink 2
  echo first.name, " ", s[1].name
  let r = s.pop()
  echo r.id, " ", first.id
  s.setLen 0

proc strings =
  var s = newStringOfCap(64)
  for i in 0 ..< 40: s.add char(ord('a') + i mod 26)
  echo strlen(toCString(s))
  s.setLen 20
  echo strlen(toCString(s)), " ", s
  s.shrink 3
  s.add "defgh, and then much more than there was before, so that it grows"
  var t = s             # shares the block
  t.add '!'
  s.setLen 5
  echo s, " ", t.len, " ", strlen(toCString(t))
  let p = beginStore(s, 30)
  for i in 0 ..< 30: p[i] = 'x'
  endStore s
  echo s, s.len
  s.setLen 0
  s.add 'y'
  echo s & t.substr(0, 4)

moves()
lengths()
objects()
strings()
