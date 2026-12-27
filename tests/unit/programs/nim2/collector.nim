## The collector of --mm:refc finds everything that is only in variables, in several threads too.
import std/[strutils, sequtils, tables, algorithm]
type
  Tree = ref object
    left, right: Tree
    label: string
    items: seq[int]
  Shape = ref object of RootObj
    id: int
  Circle = ref object of Shape
    r: string
var freed = 0
proc done(t: Tree) = inc freed
proc build(depth: int): Tree =
  new(result, done)
  result.label = "d" & $depth
  result.items = toSeq(0 ..< depth)
  if depth > 0:
    result.left = build(depth - 1)
    result.right = build(depth - 1)
proc count(t: Tree): int =
  if t == nil: 0 else: 1 + count(t.left) + count(t.right) + t.items.len + t.label.len
method name(s: Shape): string {.base.} = "shape" & $s.id
method name(c: Circle): string = "circle" & c.r
proc temporary(n: int): string =       # values that are only in variables while the collector runs
  var parts: array[5, string]
  for i in 0 .. 4: parts[i] = repeat(chr(ord('a') + i), n)
  let kept = build(3)
  for i in 0 ..< 200: discard newSeq[string](50)
  GC_fullCollect()
  result = parts.join("-") & $count(kept)
proc ring(n: int) =
  let first = Tree(label: "ring")
  var last = first
  for i in 1 ..< n:
    last.left = Tree(label: "r" & $i)
    last = last.left
  last.left = first
proc work(n: int) {.thread.} =
  var t = initTable[string, seq[string]]()
  for i in 0 ..< n:
    t.mgetOrPut($(i mod 13), @[]).add repeat("x", i mod 9)
    if i mod 50 == 0: GC_fullCollect()
  var sum = 0
  for k, v in t:
    for s in v: sum += s.len
  doAssert sum == foldl(toSeq(0 ..< n), a + b mod 9, 0)
for i in 0 ..< 30: doAssert count(build(4)) == count(build(4))
echo temporary(3)
for i in 0 ..< 40: ring(20)
GC_fullCollect()
echo freed > 500
var shapes: seq[Shape] = @[Shape(id: 1), Circle(id: 2, r: "x")]
for i in 0 ..< 300: shapes.add(if i mod 2 == 0: Shape(id: i) else: Circle(id: i, r: $i))
GC_fullCollect()
echo shapes.mapIt(it.name).sorted.join(",").len
var threads: array[3, Thread[int]]
for i in 0 .. 2: createThread(threads[i], work, 200 + i)
joinThreads(threads)
let add = block:
  var calls = 0
  proc(x: int): string = (inc calls; $x & "/" & $calls)
GC_fullCollect()
echo add(4), " ", add(5)
try:
  try: discard parseInt("zz")
  finally: GC_fullCollect()
except ValueError as e: echo e.msg
echo getOccupiedMem() < 4_000_000
