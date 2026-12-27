## Each argument breaks one contract.
import std / [syncio, cmdline, strutils]
import lists
{.feature: "externalProofs".}

type
  Stack = object
    items: seq[int]
    top: int
  Shape = ref object of RootObj
    size: int
  Square = ref object of Shape

proc half(x: int): int {.ensures: result * 2 == x.} =
  if x == 0: return 0
  return x div 2

proc push(s: var Stack; x: int) {.ensures: s.items.len == old(s.items.len) + 1 and s.top == x.} =
  s.items.add x
  if x != 3: s.top = x

proc next(n: int): int =
  {.assume: n < 10.}
  result = n + 1

proc total(s: seq[int]): int =
  result = 0
  for x in items(s):
    {.invariant: result >= 0.}
    result += x

iterator down(n: int): int {.requires: n > 0.} =
  var i = n
  while i > 0:
    yield i
    dec i

proc walk(n: int) =
  for k in down(n): echo k

method area(s: Shape): int {.base, ensures: result >= 0.} = s.size
method area(s: Square): int {.ensures: result >= 0.} = -s.size * s.size

proc checked(x: int): int {.raises, requires: x > 0, ensures: result == x.} =
  if x > 100: raise ValueError
  result = min(x, 50)

proc cAbs(x: int32): int32 {.importc: "abs", header: "<stdlib.h>", requires: x > -10.}

proc outer(n: int): int =
  var sum = 0
  proc inner(by: int) {.closure, ensures: sum > by.} = sum += by
  inner n
  result = sum

proc run(what: string) {.raises.} =
  case what
  of "ensures": discard half(7)
  of "requires": echo second(@[1])
  of "old":
    var s = Stack(items: @[], top: 0)
    push s, 1
    push s, 3
  of "assume": echo next(30)
  of "invariant": echo total(@[1, -4, 5])
  of "generic": echo largest(["a", "b", "c"])
  of "yield":
    for i in downTo(1, 0): echo i
  of "loop": walk 0
  of "method":
    let s: Shape = Square(size: 2)
    echo area(s)
  of "raises":
    try: echo checked(200)
    except: echo "raised"
    echo checked(51)
  of "value":
    let f = checked
    echo f(-what.len)
  of "c": echo cAbs(int32(-20 * what.len))
  of "nested": echo outer(4)
  of "library":
    let s = @["x", "y"]
    echo s[what.len]
  of "countup":
    for i in countup(0'i8, 120'i8, 100): echo i
  of "assert":
    let n = what.len
    {.assert: n < 6.}
  else: discard

try: run paramStr(1)
except: echo "failed"
