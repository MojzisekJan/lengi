# lengi: --contracts
# Contracts that hold, in many forms.
import std / [syncio, strutils, tables, math]
{.feature: "externalProofs".}
{.feature: "assumeSync".}

type
  Tone = enum dull, mid, bright
  Point = object
    x, y: int
  Stack = object
    items: seq[string]
  Handle = object
    id: int
  Node = ref object
    next: nil Node
    value: int
  Shape = ref object of RootObj
    size: int
  Square = ref object of Shape

proc `=destroy`(h: Handle) = (if h.id > 0: echo "closed ", h.id)
proc `=wasMoved`(h: var Handle) = h.id = 0
proc `=copy`(dest: var Handle; src: Handle) {.error.}
proc `=dup`(src: Handle): Handle {.error.}

proc open(id: int): Handle {.requires: id > 0, ensures: result.id == id.} = Handle(id: id)

proc close(h: sink Handle): int {.requires: h.id > 0, ensures: result > 0.} =
  result = h.id

proc isOpen(h: Handle): bool {.ensures: result == (h.id > 0).} = h.id > 0

proc push(s: var Stack; x: sink string) {.ensures: s.items.len == old(s.items.len) + 1.} = s.items.add x

proc pop(s: var Stack): string {.requires: s.items.len > 0, ensures: s.items.len == old(s.items.len) - 1.} =
  result = s.items.pop()

proc top(s: var Stack): var string {.requires: s.items.len > 0, ensures: result.len >= 0.} = s.items[s.items.len - 1]

proc parse(s: string): int {.raises, requires: s.len > 0, ensures: result >= 0.} =
  if s[0] == '-': raise ValueError
  result = 0
  for c in items(s):
    {.invariant: result >= 0.}
    if c notin {'0'..'9'}: return 1000
    result = 10 * result + ord(c) - ord('0')

proc fill(a: out Point; v: int) {.ensures: a.x == v and a.y == v.} = a = Point(x: v, y: v)

proc split(n: int): (int, int) {.requires: n >= 0, ensures: result[0] + result[1] == n.} = (n div 2, n - n div 2)

proc mix(a, b: Tone): Tone {.ensures: result >= a or result >= b.} = (if a > b: a else: b)

proc half(x: float): float {.requires: x == x, ensures: result * 2.0 == x.} = x / 2.0

proc fact(n: int): int {.requires: n >= 0 and n < 15, ensures: result >= n.} =
  if n <= 1: 1 else: n * fact(n - 1)

proc last(n: Node): Node {.ensures: result.value > 0.} =
  result = n
  while true:
    let more = result.next
    if more == nil: break
    result = more

proc sum(s: openArray[int]): int {.requires: s.len > 0, ensures: result >= s[0] or result < s[0].} =
  result = 0
  for x in items(s): result += x

proc fill(a: var openArray[int]; value: int) {.requires: a.len > 0, ensures: a.len == old(a.len) and a[0] == value.} =
  for i in 0 ..< a.len: a[i] = value

proc join2[T](a, b: seq[T]): seq[T] {.requires: a.len + b.len < 100, ensures: result.len == a.len + b.len.} =
  result = a
  for x in items(b): result.add x

iterator pairsOf(n: int): (int, int) {.requires: n >= 0, ensures: result[0] < n and result[1] <= n.} =
  for i in 0 ..< n:
    yield (i, i + 1)

iterator slots(s: var seq[int]): var int {.ensures: result >= 0.} =
  for i in 0 ..< s.len:
    yield s[i]

iterator words(s: string): string {.requires: s.len > 0, ensures: result.len > 0.} =
  for w in split(s, ' '):
    if w.len > 0: yield w

method area(s: Shape): int {.base, requires: s.size > 0, ensures: result >= s.size.} = s.size
method area(s: Square): int {.ensures: result == s.size * s.size.} = s.size * s.size

proc cAbs(x: int32): int32 {.importc: "abs", header: "<stdlib.h>", requires: x > -100, ensures: result >= 0.}
proc forC(x: int32): int32 {.exportc: "forC", ensures: result > x.} = x + 1'i32

proc counter(start: int): proc (by: int): int {.closure.} =
  var n = start
  proc step(by: int): int {.closure, requires: by > 0, ensures: result == n and n == old(n) + by.} =
    n += by
    result = n
  result = step

proc find(s: string; c: char): int {.ensures: result == -1 or s[result] == c.} =
  for i in 0 ..< s.len:
    if s[i] == c: return i
  result = -1

proc calls(n: var int): int =
  inc n
  result = n

proc locked(n: var int): int {.ensures: n == 0 and result > 0.} =
  n = 5
  defer: n = 0
  return n

converter toPoint(x: int): Point {.ensures: result.x == x.} = Point(x: x, y: 0)

template twice(x: int): int =
  {.assume: x < 1000.}
  2 * x

const Most = 10
var used = 0

proc take() {.requires: used < Most, ensures: used == old(used) + 1.} = inc used

proc main() =
  let h = open(3)
  echo isOpen(h)
  echo close(h)
  var s = Stack(items: @[])
  push s, "a"
  push s, "b"
  top(s).add "c"
  echo pop(s), " ", s.items.len
  try:
    echo parse("120"), " ", parse("1x")
    echo parse("-1")
  except: echo "not a number"
  var p: Point
  fill p, 7
  echo p.x + p.y
  let (a, b) = split(9)
  echo a, " ", b
  echo mix(dull, bright), " ", mix(mid, dull)
  echo half(5.0)
  echo fact(6)
  let tail = last(Node(next: Node(next: nil, value: 2), value: 1))
  echo tail.value
  echo sum([3, 4]), " ", sum(@[5])
  var many = @[1, 2, 3]
  fill many, 7
  echo sum(many)
  echo join2(@["x"], @["y", "z"]).len, " ", join2(@[1.5], @[]).len
  for x, y in pairsOf(2): echo x, y
  var n = 1
  for x, y in pairsOf(calls(n)): echo x, y, n
  var list = @[1, 2]
  for x in slots(list): x += 1
  echo list[0], list[1]
  for w in words("one  two"): echo w
  echo area(Shape(size: 3)), " ", area(Square(size: 3))
  echo cAbs(-5), forC(4)
  let f = counter(10)
  echo f(1), " ", f(2)
  echo find("hello", 'l'), find("hello", 'z')
  var k = 0
  echo locked(k), k
  let q: Point = 4
  echo q.x
  echo twice(21)
  take()
  take()
  echo used
  let g = fact
  echo g(5)
  echo max(3, 4), min(2.5, 1.0), clamp(7, 1, 5)
  var t = initTable[string, int]()
  t["a"] = 1
  for key, value in pairs(t): echo key, value
  for i in countdown(5, 1, 2): echo i
  for i in dull .. bright: echo i
  for i in 'a' .. 'c': echo i
  echo rfind("abca", 'a'), " ", strip("  x "), " ", "a,b".split(',').len
main()
