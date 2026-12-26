# lengi: --array-bounds
# Correct uses of pointers to arrays that are fields, and the ways from there to the rest of the object.
import std/syncio

type
  Item = object
    id: int32
    data: array[4, int32]
    next: int32
  Whole = object
    data: array[4, int32]
    more: int32
  Grid = object
    cells: array[3, array[4, int32]]
    count: int32
  Tail = object
    len: int32
    data: array[1, int32]
  Kind = enum
    Small, Large
  Variant = object
    case kind: Kind
    of Small: a: array[2, int32]
    of Large: b: array[6, int32]
  Lists = object
    names: array[2, string]
    numbers: array[2, seq[int]]
    n: int

template at[T](p: ptr T; i: int): untyped = cast[ptr UncheckedArray[T]](p)[i]

proc fill(a: var array[4, int32]; x: int32) =
  for i in 0 ..< 4: a[i] = x + int32(i)

proc sum(a: openArray[int32]): int32 =
  result = 0'i32
  for x in a: result += x

proc endPointer(it: var Item) =
  ## The address behind the last element may be computed and compared.
  var p = addr it.data[0]
  let past = cast[ptr int32](cast[uint](p) + uint(sizeof(it.data)))
  var s = 0'i32
  while p != past:
    s += p[]
    p = cast[ptr int32](cast[uint](p) + 4'u)
  echo "sum ", s, " distance ", cast[int](past) - cast[int](addr it.data[1])

proc backToObject(it: var Item) =
  let p = addr it.data[2]
  let start = cast[ptr Item](cast[uint](p) - (cast[uint](addr it.data[0]) - cast[uint](addr it)) - 8'u)
  start.next = 77'i32
  echo it.next, " ", start.id

proc firstField(w: var Whole) =
  let p = addr w.data
  cast[ptr Whole](p).more = 5'i32
  var copy = default(Whole)
  copyMem(addr copy.data[0], addr w.data[0], sizeof(Whole))
  echo copy.more, " ", copy.data[3]
  zeroMem(addr copy.data, sizeof(Whole))
  echo copy.more

proc bytes(w: var Whole) =
  var s = 0
  for i in 0 ..< sizeof(Whole): s += int(cast[ptr UncheckedArray[uint8]](addr w)[i])
  echo s

proc flatGrid(g: var Grid) =
  let p = cast[ptr UncheckedArray[int32]](addr g.cells[0][0])
  for i in 0 ..< 12: p[i] = int32(i)
  echo g.cells[2][3], " ", at(addr g.cells[1][0], 5)

proc openEnd =
  let t = cast[ptr Tail](alloc0(sizeof(Tail) + 3 * sizeof(int32)))
  let p = cast[ptr UncheckedArray[int32]](addr t.data[0])
  for i in 0 ..< 4: p[i] = int32(i * i)
  echo p[3]
  dealloc t

proc lists(x: var Lists) =
  let names = cast[ptr UncheckedArray[string]](addr x.names[0])
  let numbers = cast[ptr UncheckedArray[seq[int]]](addr x.numbers[0])
  names[1] = "a name that does not fit into the short form of a string"
  names[1].add "!"
  for i in 0 ..< 100: numbers[1].add i
  numbers[1].shrink 10
  for i in 0 ..< 100: numbers[1].add i
  x.numbers[1].add 5
  for i in 0 ..< 100: numbers[1].add i
  echo x.names[1].len, " ", x.numbers[1].len, " ", numbers[1][numbers[1].len-1]

proc main =
  var it = Item(id: 1'i32, data: [1'i32, 2, 3, 4], next: 9'i32)
  endPointer it
  backToObject it
  fill it.data, 10'i32
  echo sum(it.data), " ", sum(toOpenArray(it.data, 1, 2))
  var w = Whole(data: [1'i32, 2, 3, 4], more: 0'i32)
  firstField w
  bytes w
  var g = default(Grid)
  flatGrid g
  openEnd()
  var v = Variant(kind: Large, b: [1'i32, 2, 3, 4, 5, 6])
  echo at(addr v.b[0], 5)
  var x = default(Lists)
  lists x
  # many arrays, so that ids are used again
  var total = 0
  for i in 0 ..< 30000:
    var one = Item(id: int32(i), data: [1'i32, 2, 3, 4], next: 0'i32)
    total += int(at(addr one.data[0], i and 3))
  echo total
main()
