# lengi: --laws
# What looks like a broken law and is none.
import std / [syncio, colors, tables, sets, hashes, algorithm, heapqueue, strutils]
{.feature: "assumeSync".}
type
  Kind = enum Leaf, Branch
  Tree = ref object
    case kind: Kind
    of Leaf: text: string
    of Branch: parts: seq[Tree]
  Task = object
    priority: int
    name: string
  Edge[T] = object
    a, b: T
  Name = distinct string
  File = distinct string
  P = object
    x: float
    list: seq[float]
  Interval = object
    first, last: int

func `==`(a, b: Tree): bool {.noinline.} =
  if a.kind != b.kind: return false
  case a.kind
  of Leaf: result = a.text == b.text
  of Branch:
    if a.parts.len != b.parts.len: return false
    for i in 0 ..< a.parts.len:
      if not (a.parts[i] == b.parts[i]): return false
    result = true
func hash(t: Tree): Hash {.noinline.} =
  case t.kind
  of Leaf: result = hash(t.text)
  of Branch: result = hash(t.parts.len)

proc trees() =
  var t = initTable[Tree, int]()
  for i in 0 ..< 12:
    let leaf = Tree(kind: Leaf, text: "a text that is too long for its variable " & $(i mod 5))
    t[leaf] = i
    t[Tree(kind: Branch, parts: @[leaf, Tree(kind: Leaf, text: $(i mod 2))])] = i
  echo t.len

# The order is by priority alone, and `==` looks at the name too.
func `<`(a, b: Task): bool {.noinline.} = a.priority < b.priority
func `==`(a, b: Task): bool {.noinline.} = a.priority == b.priority and a.name == b.name

proc tasks() =
  var q = initHeapQueue[Task]()
  var s: seq[Task] = @[]
  for i in 0 ..< 9:
    q.push Task(priority: i mod 3, name: $i)
    s.add Task(priority: i mod 3, name: $i)
  while q.len > 0: write stdout, $q.pop.priority
  sort s        # `cmp` of the library gives 1 in both directions for two names with the same priority
  echo s[0].priority, s[8].priority, s[0] == s[1]

func `==`[T: Keyable](x, y: Edge[T]): bool {.noinline.} =
  (x.a == y.a and x.b == y.b) or (x.a == y.b and x.b == y.a)
func hash[T: Keyable](e: Edge[T]): Hash {.noinline.} = hash(e.a) xor hash(e.b)

proc edges() =
  var s = initHashSet[Edge[int]]()
  var t = initHashSet[Edge[string]]()
  for i in 0 ..< 12:
    s.incl Edge[int](a: i mod 4, b: i mod 3)
    t.incl Edge[string](a: $(i mod 4), b: $(i mod 3))
  echo s.len, " ", t.len

func `==`(a, b: Name): bool {.noinline.} = cmpIgnoreCase(string(a), string(b)) == 0
func hash(n: Name): Hash {.noinline.} = hashIgnoreCase(string(n))
func `==`(a, b: File): bool {.noinline.} = string(a) == string(b)
func hash(f: File): Hash {.noinline.} = hash(string(f))

proc names() =
  var n = initTable[Name, int]()
  var f = initTable[File, int]()
  for s in ["Host", "host", "Accept", "accept", "Date", "Via", "Server", "via"]:
    n[Name(s)] = s.len
    f[File(s)] = s.len
  echo n.len, " ", f.len

# A float that is no number is not equal to itself.
func `==`(a, b: P): bool {.noinline.} = a.x == b.x and a.list.len == b.list.len
proc zero(): float {.noinline.} = 0.0
proc floats() =
  let nan = zero() / zero()
  let a = P(x: nan, list: @[1.0, nan])
  echo a == a
  var s = @[3.0, nan, 1.0, 2.0]
  sort s, proc (a, b: float): int = (if a < b: -1 elif b < a: 1 else: 0)
  echo s.len

# Not every two intervals have an order. Nothing sorts them.
func `<`(a, b: Interval): bool {.noinline.} = a.last < b.first
proc intervals() =
  let s = @[Interval(first: 1, last: 3), Interval(first: 2, last: 6), Interval(first: 5, last: 7)]
  for a in s:
    for b in s: write stdout, (if a < b: "<" else: ".")
  echo ""

var comparisons = 0
proc sorts() =
  var s = @[5, 13, 22, 3, 41]
  sort s, proc (a, b: int): int =
    inc comparisons
    if comparisons mod 4 == 0: echo "compare ", a, " and ", b
    cmp(a mod 10, b mod 10)
  echo comparisons, " ", s[0], s[1], s[2], s[3], s[4]
  sort s, proc (a, b: int): int = b - a
  echo s[0]

proc compareAndPrint(a, b: string): int {.noinline.} =
  echo a, " ", b
  result = a.len - b.len

# These two are no orders.
proc sum(a, b: int): int = 2 * a + 3 * b
proc compareLetters(a, b: string): int {.noinline.} =
  ## The number of letters that are not the same.
  result = abs(a.len - b.len)
  for i in 0 ..< min(a.len, b.len):
    if a[i] != b[i]: inc result

proc others() =
  echo int(mix(Color(0x0a2814ff), Color(0x050a03ff), sum)) > 0
  echo compareLetters("house", "mouse"), compareLetters("mouse", "house"), compareLetters("house", "home")

trees()
tasks()
edges()
names()
floats()
intervals()
sorts()
others()
echo compareAndPrint("a", "bc")
