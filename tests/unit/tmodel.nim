## Compares the results that lengi shows for small programs with atomic variables with those that C++20 allows. Run it in
## the root folder of the project, after `build.sh`.
##
## The allowed results are found here in another way than in lengi: all ways to give every load a store and every
## variable an order of its stores are tried, and the rules of the standard sort out those that do not exist. Two rules
## are stricter than the standard, as the guide says: no circle of loads and stores in different threads, which keeps
## values out of thin air away, and the order of all operations with sequential consistency agrees with "happens before".
##
## A program is a list of threads as in programs/orders.nim. The usual small programs also run with seeds: every allowed
## result has to come up there too. An argument is the number of random programs, a second one the number of the first.
## `tmodel native` runs the usual programs compiled instead, many times, and shows what this processor does.

import std / [syncio, os, strutils, algorithm, cmdline]
import runorders

{.feature: "assumeSync".}

type
  Kind = enum
    Load, Store, Update, Fence

  Event = object
    kind: Kind
    letter: char
    thread, variable: int
    acquires, releases, strict: bool
    failAcquires, failStrict: bool       ## of a compare-exchange
    a, b: int                            ## the numbers of the step
    # of one execution:
    source: int                          ## the event whose value it reads, -1 for the start value
    seen, written: int
    isLoad, isStore: bool
    flaky: bool
    place: int                           ## in the order of the stores to the variable, 0 for the start value

  Relation = array[16, uint32]           ## by event the events after it

var
  events: seq[Event] = @[]
  allowed: seq[string] = @[]
  rounds = ""            ## the folder with the compiled program rounds.nim
  threadCount = 0

proc digit(c: char): int = ord(c) - ord('0')

proc parse(threads: openArray[string]) =
  events = @[]
  threadCount = threads.len
  for t in 0 ..< threads.len:
    let s = threads[t]
    var i = 0
    while i < s.len:
      var e = default(Event)
      e.letter = s[i]
      e.thread = t
      let order = if s[i] == 'f': 's' elif s[i] == 'h': s[i+1] else: s[i+2]
      e.kind = case s[i]
               of 'l': Load
               of 's': Store
               of 'f', 'h': Fence
               else: Update
      if e.kind != Fence: e.variable = ord(s[i+1]) - ord('x')
      e.strict = order == 's'
      e.releases = e.kind != Load and order in {'a', 'b', 's'}
      e.acquires = if e.kind == Load: order in {'a', 's'} else: e.kind != Store and order in {'q', 'b', 's'}
      e.failStrict = order in {'s', 'm'}
      e.failAcquires = order in {'a', 'q', 'b', 's', 'm'}
      case s[i]
      of 'l': i += 3
      of 'f': i += 1
      of 'h': i += 2
      of 'c', 'w':
        e.a = digit(s[i+3])
        e.b = digit(s[i+4])
        i += 5
      else:
        e.a = digit(s[i+3])
        i += 4
      events.add e

proc has(r: Relation; a, b: int): bool {.inline.} = (r[a] and (1'u32 shl uint32(b))) != 0'u32
proc put(r: var Relation; a, b: int) {.inline.} = r[a] = r[a] or (1'u32 shl uint32(b))

proc close(r: var Relation) =
  for k in 0 ..< events.len:
    for i in 0 ..< events.len:
      if has(r, i, k): r[i] = r[i] or r[k]

proc hasCircle(r: Relation): bool =
  result = false
  for i in 0 ..< events.len:
    if has(r, i, i): return true

proc comesBefore(a, b: Event): bool =
  ## By the order of the stores to their variable.
  a.variable == b.variable and a.kind != Fence and b.kind != Fence and
    (a.place < b.place or a.place == b.place and a.isStore and b.isLoad and not b.isStore)

proc happensBefore(): Relation =
  result = default(Relation)
  for i in 0 ..< events.len:
    for j in i + 1 ..< events.len:
      if events[i].thread == events[j].thread: put result, i, j
  for r in 0 ..< events.len:
    if not events[r].isLoad: continue
    var head = events[r].source
    while head >= 0:
      for i in 0 .. head:
        let gives = i == head and events[i].releases or
          events[i].kind == Fence and events[i].releases and events[i].thread == events[head].thread
        if not gives: continue
        for k in r ..< events.len:
          let takes = k == r and events[k].acquires or
            events[k].kind == Fence and events[k].acquires and events[k].thread == events[r].thread
          if takes: put result, i, k
      head = if events[head].isLoad: events[head].source else: -1
  close result

proc isAllowed(): bool =
  let before = happensBefore()
  let n = events.len
  for i in 0 ..< n:
    for j in 0 ..< n:
      if i != j and has(before, i, j) and comesBefore(events[j], events[i]): return false
  var strict = default(Relation)
  template edge(x, y: int) {.untyped.} =
    if x != y: put strict, x, y
  for i in 0 ..< n:
    for j in 0 ..< n:
      if i == j: continue
      if events[i].strict and events[j].strict and has(before, i, j): put strict, i, j
      if not comesBefore(events[i], events[j]): continue
      for x in 0 ..< n:
        let first = x == i and events[i].strict or events[x].kind == Fence and events[x].strict and has(before, x, i)
        if not first: continue
        for y in 0 ..< n:
          if y == j and events[j].strict or events[y].kind == Fence and events[y].strict and has(before, j, y): edge x, y
  close strict
  result = not hasCircle(strict)

proc outcome(): string =
  result = "exit code 0 | "
  for t in 0 ..< threadCount:
    for e in events:
      if e.thread != t or e.kind in {Store, Fence}: continue
      if e.letter in {'c', 'w'}: result.add (if e.isStore: "+" else: "-")
      result.add $e.seen
    result.add " "
  for v in 0 .. 2:
    var last = 0
    var value = 0
    for e in events:
      if e.isStore and e.variable == v and e.place > last:
        last = e.place
        value = e.written
    result.add $value
  result.add "0"

proc orderStores(at: int) =
  ## Gives every store from event `at` on a place in the order of its variable, in all ways.
  if at == events.len:
    for i in 0 ..< events.len:
      if events[i].isLoad:
        let place = if events[i].source < 0: 0 else: events[events[i].source].place
        if not events[i].isStore: events[i].place = place
        elif events[i].place != place + 1: return
    if isAllowed():
      let text = outcome()
      if allowed.find(text) < 0: allowed.add text
    return
  if not events[at].isStore:
    orderStores at + 1
    return
  var most = 1
  for i in 0 ..< at:
    if events[i].isStore and events[i].variable == events[at].variable: inc most
  let old = events
  for place in 1 .. most:
    for i in 0 ..< at:
      let isLater = events[i].isStore and events[i].variable == events[at].variable and events[i].place >= place
      if isLater: inc events[i].place
    events[at].place = place
    orderStores at + 1
    events = old

proc compute(i: int; visited: var seq[int]): bool =
  ## The values of an event. False when they come out of a circle.
  if visited[i] == 2: return true
  if visited[i] == 1: return false
  visited[i] = 1
  for k in 0 ..< i:
    if events[k].thread == events[i].thread and not compute(k, visited): return false
  if events[i].kind in {Load, Update}:
    let source = events[i].source
    if source >= 0:
      if not compute(source, visited) or not events[source].isStore: return false
    events[i].seen = if source < 0: 0 else: events[source].written
  events[i].isLoad = events[i].kind in {Load, Update}
  events[i].isStore = events[i].kind in {Store, Update}
  case events[i].letter
  of 's', 'e': events[i].written = events[i].a
  of 'a': events[i].written = events[i].seen + events[i].a
  of 'c', 'w':
    let same = events[i].seen == events[i].a
    if events[i].flaky and not same: return false
    events[i].isStore = same and not events[i].flaky
    events[i].written = events[i].b
    if not events[i].isStore:
      events[i].releases = false
      events[i].acquires = events[i].failAcquires
      events[i].strict = events[i].failStrict
  else: discard
  visited[i] = 2
  result = true

proc chooseSources(at: int) =
  if at == events.len:
    let old = events
    var visited = newSeq[int](events.len)
    var good = true
    for i in 0 ..< events.len: good = good and compute(i, visited)
    if good: orderStores 0
    events = old
    return
  if events[at].kind notin {Load, Update}:
    chooseSources at + 1
    return
  for flaky in 0 .. ord(events[at].letter == 'w'):
    events[at].flaky = flaky == 1
    for source in -1 ..< events.len:
      if source == at or source >= 0 and (events[source].kind in {Load, Fence} or
          events[source].variable != events[at].variable): continue
      events[at].source = source
      chooseSources at + 1

proc resultsOf(threads: openArray[string]): seq[string] =
  parse threads
  allowed = @[]
  chooseSources 0
  sort allowed
  result = allowed

proc missing(a, b: seq[string]): seq[string] =
  ## What is only in `a`.
  result = @[]
  for x in a:
    if b.find(x) < 0: result.add x

var unclear, tested, tooMany = 0

proc compare(threads: openArray[string]) =
  ## lengi has to show every allowed result and no other one. It lets a weak compare-exchange fail without a reason only
  ## once at the same place in the code, so with two of them some results can be missing.
  let want = resultsOf(threads)
  let r = start("--all-orders:20 --outcomes", scripts(threads))
  let name = join(threads, " ")
  inc tested
  let got = outcomes(r)
  check "forbidden results of " & name, join(missing(got, want), "\n"), ""
  if count(r) in ["", "not all"]:
    inc tooMany
    return
  if count(name, 'w') < 2: check "missing results of " & name, join(missing(want, got), "\n"), ""
  else: inc unclear

proc linesOf(command: string; dest: var seq[string]) =
  let code = execShellCmd(command & " >" & Work & "/out 2>" & Work & "/err </dev/null")
  if code != 0: check command, $code & " " & contents(Work & "/err"), "0"
  for line in splitLines(contents(Work & "/out")):
    if line.len > 0 and dest.find(line) < 0: dest.add line

proc withSeeds(threads: openArray[string]) =
  const
    Rounds = 2000
    Seeds = 100
  var want: seq[string] = @[]
  for r in resultsOf(threads): want.add r.substr("exit code 0 | ".len)
  let name = join(threads, " ")
  var arguments = rounds & " " & $Rounds
  for t in threads: arguments.add " " & quoteShell(t)
  var got: seq[string] = @[]
  for seed in 0 ..< Seeds:
    linesOf "bin/lengi --seed:" & $seed & " " & arguments, got
    check "forbidden with seeds, " & name, join(missing(got, want), "\n"), ""
    if missing(want, got).len == 0: break
  check "missing with seeds, " & name, join(missing(want, got), "\n"), ""

proc native(threads: openArray[string]) =
  ## Load buffering is allowed in C++ and not in `resultsOf`.
  const Rounds = 300_000
  let want = resultsOf(threads)
  var arguments = ""
  for t in threads: arguments.add " " & quoteShell(t)
  var got: seq[string] = @[]
  linesOf rounds & "/rounds count " & $Rounds & arguments, got
  echo join(threads, " "), ", ", want.len, " allowed"
  for line in got:
    let result = line.substr(0, line.rfind("  ") - 1)
    echo "  ", line, (if want.find("exit code 0 | " & result) < 0: "   not in the model" else: "")

type Way = enum
  Orders, Seeds, Native

proc classic(threads: openArray[string]; way: Way) =
  case way
  of Orders: compare threads
  of Seeds: withSeeds threads
  of Native: native threads

proc classics(way: Way) =
  for o in ["r", "a", "s"]:
    for s in ["r", "a", "s"]:
      classic ["sx" & s & "1ly" & o, "sy" & s & "1lx" & o], way          # store buffering
      classic ["sx" & s & "1sy" & s & "1", "ly" & o & "lx" & o], way     # message passing
      classic ["sxr1sy" & s & "1", "ly" & o & "lxr"], way
      classic ["sxs1sy" & s & "1", "ly" & o & "lxs"], way
      classic ["lx" & o & "sy" & s & "1", "ly" & o & "sx" & s & "1"], way     # load buffering
      classic ["sx" & s & "1", "sy" & s & "1", "lx" & o & "ly" & o, "ly" & o & "lx" & o], way     # IRIW
      classic ["sx" & s & "1sy" & o & "2", "sy" & s & "1sx" & o & "2"], way     # two stores each
      classic ["sx" & s & "1sx" & s & "2", "lx" & o & "lx" & o], way     # coherence
      classic ["sx" & s & "1", "sx" & o & "2", "lxrlxr", "lxrlxr"], way
      classic ["sx" & s & "1", "lx" & o & "sy" & s & "1", "ly" & o & "lx" & o], way     # write to read
      classic ["sx" & s & "2sy" & s & "1", "ly" & o & "sx" & o & "1"], way     # S
      classic ["sx" & s & "1sy" & s & "1", "sy" & o & "2lx" & o], way     # R
      classic ["sxr1sy" & s & "1", "ayr1", "ly" & o & "lxr"], way     # a release sequence
      classic ["sxr1sy" & s & "1syr2", "ly" & o & "lxr"], way     # and what is none since C++20
  for f in ["f", "ha", "hq", "hb"]:
    for g in ["f", "ha", "hq", "hb"]:
      classic ["sxr1" & f & "lyr", "syr1" & g & "lxr"], way
      classic ["sxr1" & f & "syr1", "lyr" & g & "lxr"], way
      classic ["sxr1" & f & "syr2", "syr1" & g & "sxr2"], way
  classic ["sxr1", "syr1", "lxrflyr", "lyrflxr"], way
  classic ["wxr01", "wxr02"], way
  classic ["cxr01", "cxr02"], way
  classic ["lyrwxr02", "cxr02sys1"], way     # a weak one can only fail before an update
  for c in ["c", "w"]:       # only a failure has sequential consistency
    classic ["sys1" & c & "xm05", "sxs1lys"], way
    classic ["sys1" & c & "xm75", "sxs1lys"], way
  classic ["axr1", "axr1", "axr1"], way
  classic ["axr1lxr", "sxr0", "axr1"], way

# --- random programs

var random = 0'u64

proc below(n: int): int =
  random = random * 6364136223846793005'u64 + 1442695040888963407'u64
  result = int((random shr 33'u64) mod uint64(n))

proc oneOf(s: string): string = $s[below(s.len)]

proc step(kinds, orders: string): string =
  let v = oneOf("xxy")
  let kind = oneOf(kinds)
  var order = oneOf(orders)
  if order == "m" and kind notin ["c", "w"]: order = "r"
  let both = if order == "a": oneOf("aqb") else: order
  case kind
  of "l": "l" & v & order
  of "s": "s" & v & order & oneOf("12")
  of "e", "a": kind & v & both & oneOf("12")
  of "c", "w": kind & v & both & oneOf("01") & oneOf("12")
  of "h": "h" & oneOf("aqb")
  else: kind

proc randomPrograms(first, n: int) =
  const
    Kinds = ["ls", "ls", "lsa", "lseac", "lsf", "lshh", "lscw", "lsafh"]
    Orders = ["r", "ra", "ras", "s", "rs", "ms"]
  for i in first ..< first + n:
    random = uint64(i) * 0x9e3779b97f4a7c15'u64
    let kinds = Kinds[below(Kinds.len)]
    let orders = Orders[below(Orders.len)]
    var threads: seq[string] = @[]
    let count = 2 + ord(below(3) == 0)
    for _ in 0 ..< count:
      var s = ""
      for _ in 0 ..< (if count == 2: 2 + below(2) else: 1 + below(2)): s.add step(kinds, orders)
      threads.add s
    compare threads

proc argument(i, default: int): int =
  result = default
  if paramCount() >= i:
    try: result = parseInt(paramStr(i))
    except: discard

prepare "tmodel"
rounds = compile("tests/unit/programs/rounds.nim")
if paramCount() > 0 and paramStr(1) == "native":
  classics Native
  quit 0
classics Orders
classics Seeds
randomPrograms(argument(2, 1), argument(1, 60))
echo tested, " programs, ", tooMany, " with too many orders, ", unclear, " with several weak compare-exchanges"
finish()
