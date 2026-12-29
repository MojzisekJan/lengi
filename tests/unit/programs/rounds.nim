{.feature: "assumeSync".}
# Runs small threads many times and prints every different result once, for tests/unit/tmodel.nim. The first argument is
# the number of rounds, every other one is a thread as in orders.nim, with the steps l s e a c w f h only. With the
# argument `count` in front of it the compiled program also prints how often each result came up.
import std / [rawthreads, atomics, cmdline, syncio, strutils, algorithm]

const
  Most = 4
  MostSteps = 8

type
  Step = object
    kind: char
    variable, a, b, seen: int
    order, other: MemoryOrder
    done: bool

  Padded = object
    value: int
    space: array[15, int]        # a cache line of its own

var
  vars: array[3, Padded]
  steps: array[Most, array[MostSteps, Step]]
  lengths: array[Most, int]
  threads: array[Most, RawThread]
  rounds = 0
  turn = 0
  ended = 0

proc orderOf(c: char; stores: bool): MemoryOrder =
  case c
  of 'r': moRelaxed
  of 'm': (if stores: moRelaxed else: moSequentiallyConsistent)
  of 'a': (if stores: moRelease else: moAcquire)
  of 'q': moAcquire
  of 'b': (if stores: moAcquireRelease else: moAcquire)
  else: moSequentiallyConsistent

proc number(c: char): int = ord(c) - ord('0')

proc parse(me: int; s: string) =
  var i = 0
  while i < s.len:
    let isFence = s[i] in {'f', 'h'}
    let order = if s[i] == 'f': 's' elif isFence: s[i+1] else: s[i+2]
    var x = Step(kind: s[i], variable: 0, a: 0, b: 0, seen: 0, order: orderOf(order, s[i] != 'l'),
                 other: orderOf(order, false), done: false)
    if not isFence: x.variable = ord(s[i+1]) - ord('x')
    if s[i] in {'s', 'e', 'a', 'c', 'w'}: x.a = number(s[i+3])
    if s[i] in {'c', 'w'}: x.b = number(s[i+4])
    i += (case s[i]
          of 'f': 1
          of 'h': 2
          of 'l': 3
          of 'c', 'w': 5
          else: 4)
    steps[me][lengths[me]] = x
    inc lengths[me]

proc run(me: int) =
  for i in 0 ..< lengths[me]:
    let x = addr steps[me][i]
    let v = x.variable
    case x.kind
    of 'l': x.seen = atomicLoad(vars[v].value, x.order)
    of 's': atomicStore vars[v].value, x.a, x.order
    of 'e': x.seen = atomicExchange(vars[v].value, x.a, x.order)
    of 'a': x.seen = atomicFetchAdd(vars[v].value, x.a, x.order)
    of 'c':
      x.seen = x.a
      x.done = atomicCompareExchange(vars[v].value, x.seen, x.b, x.order, x.other)
    of 'w':
      x.seen = x.a
      x.done = atomicCompareExchangeWeak(vars[v].value, x.seen, x.b, x.order, x.other)
    else: atomicFence x.order

proc work(arg: pointer) {.nimcall.} =
  for round in 1 .. rounds:
    while atomicLoad(turn, moAcquire) < round: cpuRelax()
    run cast[int](arg)
    discard atomicFetchAdd(ended, 1, moRelease)

proc result(n: int): string =
  result = ""
  for t in 0 ..< n:
    for i in 0 ..< lengths[t]:
      let x = steps[t][i]
      if x.kind in {'c', 'w'}: result.add (if x.done: "+" else: "-")
      if x.kind notin {'s', 'f', 'h'}: result.add $x.seen
    result.add " "
  result.add $vars[0].value & $vars[1].value & $vars[2].value & "0"

proc main() {.raises.} =
  let counts = paramStr(1) == "count"
  let first = 1 + ord(counts)
  rounds = parseInt(paramStr(first))
  let n = paramCount() - first
  for t in 0 ..< n: parse t, paramStr(first + 1 + t)
  for t in 0 ..< n: create threads[t], work, cast[pointer](t)
  var found: seq[string] = @[]
  var times: seq[int] = @[]
  for round in 1 .. rounds:
    for v in 0 .. 2: atomicStore vars[v].value, 0, moRelaxed
    atomicStore ended, 0, moRelaxed
    atomicStore turn, round, moRelease
    while atomicLoad(ended, moAcquire) < n: cpuRelax()
    let r = result(n)
    let at = found.find(r)
    if at < 0:
      found.add r
      times.add 1
    else: inc times[at]
  for t in 0 ..< n: join threads[t]
  if counts:
    for i in 0 ..< found.len: found[i] = found[i] & "  " & $times[i]
  sort found
  for r in found: echo r

try: main()
except: quit 9
