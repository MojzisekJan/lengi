## `--growth`: which procs need steps that grow faster than their input.
##
## The input of a call is the number of memory cells of 8 bytes that it reads and that had their value before the
## call, or got it from outside, for example from a file. What the call has written itself is no input. The calls that
## it makes belong to it. So the size is known for a list, a tree and a text alike, without a word from the user.
## Arguments in registers are not memory: a proc that gets only a number has no input here.
##
## To count the cells of all running calls at once, each cell keeps the time of its last access, and the time goes on
## with each call. A cell that is read and that was last used before the innermost call began is new for this call. It
## is not new for the first caller that began before that last use, so it is taken away there. When a call ends, its
## input is added to that of its caller. The result is exact for every caller.
##
## The costs of a call are its steps, which are calls and jumps backwards, and one more for each cell that a copy or a
## similar function moves at once.

import std / [syncio, tables, algorithm, strutils, math]
import values, calls, report, messages

type
  Cells = unchecked ptr UncheckedArray[uint64]

  Shadow = object
    ## The times for one allocation.
    base, born: uint64       ## `born`: its first time, for a cell that was not used yet
    count: int
    cells: Cells             ## the time, and below it the thread. 0: not used yet

  Active = object
    ## A running call.
    depth: int
    start: uint64
    id: int32
    input: int               ## without what belongs to the callers only
    costs: int64             ## of the thread when the call began
    worst: int64             ## of the most expensive call that it made
    worstId: int32

  Point = object
    ## The calls with a similar input.
    count: int
    input, costs: float      ## sums

  Grown = object
    points: Table[int32, Point]
    calls: int
    largest, largestCosts: int     ## the call with the largest input
    place: SrcPos                  ## from where it was called
    top: int64                     ## the highest costs of a call
    worst: int64                   ## and those of the most expensive one that it made
    worstId: int32

  Growth* = object
    on*: bool
    outside*: bool           ## what is written now comes from outside of the program
    time: uint64
    shadows: seq[Shadow]     ## by the number of the allocation
    running: seq[seq[Active]]    ## by thread
    moved: seq[int64]            ## by thread: the cells that were moved at once
    procs: seq[Called]
    ids: Table[int, int32]
    grown: seq[Grown]

  Fit = object
    power, error: float      ## the costs are about a + b * input ^ power. The error is relative

  Finding = object
    id: int
    power: float
    small, smallCosts: int   ## a point at the start

const ThreadBits = 16

proc cCalloc(n, size: int): Cells {.importc: "calloc", header: "<stdlib.h>".}
proc cFree(p: pointer) {.importc: "free", header: "<stdlib.h>".}

proc initGrowth*(): Growth =
  Growth(on: false, outside: false, time: 1'u64, shadows: @[], running: @[], moved: @[], procs: @[],
         ids: initTable[int, int32](), grown: @[])

proc stamp(g: Growth; thread: int): uint64 {.inline.} =
  (g.time shl uint64(ThreadBits)) or uint64(thread and 0xffff)

# Procs

proc idOf*(g: Growth; key: int): int32 = g.ids.getOrDefault(key, -1'i32)
  ## Of a proc, `key` is its address. -1 before `addProc`.

proc addProc*(g: var Growth; key: int; p: Called): int32 =
  result = int32(g.procs.len)
  g.ids[key] = result
  g.procs.add p
  g.grown.add Grown(points: initTable[int32, Point](), calls: 0, largest: 0, largestCosts: 0, place: noPos(), top: 0'i64,
                    worst: 0'i64, worstId: -1'i32)

proc drop(g: var Growth; thread, depth: int) =
  ## Frames that are gone without a note.
  while g.running[thread].len > 0 and g.running[thread][g.running[thread].len - 1].depth >= depth:
    let one = g.running[thread].pop()
    let top = g.running[thread].len - 1
    if top >= 0: g.running[thread][top].input += one.input

proc knowThread(g: var Growth; thread: int) =
  while g.running.len <= thread:
    g.running.add @[]
    g.moved.add 0'i64

proc begins*(g: var Growth; thread, depth: int; id: int32; steps: int64) =
  ## A proc of the library belongs to its caller, like a part of its code.
  knowThread g, thread
  drop g, thread, depth
  if not g.procs[int(id)].isOwn: return
  inc g.time
  g.running[thread].add Active(depth: depth, start: g.time, id: id, input: 0, costs: steps + g.moved[thread], worst: 0'i64,
                               worstId: -1'i32)

proc bucket(n: int): int32 =
  ## Equal for sizes that differ by less than one eighth.
  var shift = 0
  while n shr shift >= 16: inc shift
  result = int32(shift * 16 + (n shr shift))

proc ends*(g: var Growth; thread, depth: int; steps: int64; isLargest: var bool): int32 =
  ## The number of the proc, or -1. `isLargest`: the place of the call is needed, see `setPlace`.
  isLargest = false
  result = -1'i32
  if thread >= g.running.len: return
  let top = g.running[thread].len - 1
  if top < 0 or g.running[thread][top].depth != depth: return
  let one = g.running[thread].pop()
  result = one.id
  let costs = steps + g.moved[thread] - one.costs
  let own = addr g.grown[int(one.id)]
  inc own.calls
  let key = bucket(one.input)
  var p = own.points.getOrDefault(key, Point(count: 0, input: 0.0, costs: 0.0))
  inc p.count
  p.input += float(one.input)
  p.costs += float(costs)
  own.points[key] = p
  if own.calls == 1 or one.input > own.largest or one.input == own.largest and int(costs) > own.largestCosts:
    own.largest = one.input
    own.largestCosts = int(costs)
    isLargest = true
  if costs > own.top:
    own.top = costs
    own.worst = one.worst
    own.worstId = one.worstId
  if top > 0:
    let caller = addr g.running[thread][top - 1]
    caller.input += one.input
    if costs > caller.worst:
      caller.worst = costs
      caller.worstId = one.id

proc setPlace*(g: var Growth; id: int32; pos: SrcPos) = g.grown[int(id)].place = pos

# Memory

proc forget(s: var Shadow) =
  if s.cells != nil: cFree cast[pointer](s.cells)
  s.cells = nil
  s.count = 0

proc shadowOf(g: var Growth; id: int; base: uint64; size: int): var Shadow =
  while g.shadows.len <= id: g.shadows.add Shadow(base: 0'u64, born: 0'u64, count: 0, cells: nil)
  if g.shadows[id].base != base:         # the number belongs to another allocation now
    forget g.shadows[id]
    g.shadows[id].base = base
    g.shadows[id].born = 0'u64
  if g.shadows[id].cells == nil and size > 0:
    g.shadows[id].count = (size + 7) shr 3
    g.shadows[id].cells = cCalloc(g.shadows[id].count, 8)
    if g.shadows[id].cells == nil: quit "lengi: out of memory"
  result = g.shadows[id]

proc allocated*(g: var Growth; thread: int; p: Pointer) =
  ## A new heap block. Its first contents, zeros or a copy, come from the call that runs now.
  if p.prov == NoAlloc or p.address == 0'u64: return
  shadowOf(g, int(p.prov), p.address, 0).born = stamp(g, thread)

proc released*(g: var Growth; p: Pointer) =
  let id = int(p.prov)
  if id > 0 and id < g.shadows.len and g.shadows[id].base == p.address: forget g.shadows[id]

proc readFirst(g: var Growth; thread: int; last: uint64) =
  ## A cell is read that was used at the time `last`, by the innermost call at the earliest if that is later than its
  ## start.
  let top = g.running[thread].len - 1
  if top < 0: return
  let isMine = last != 0'u64 and int(last and 0xffff'u64) == thread
  let time = last shr uint64(ThreadBits)
  if isMine and time >= g.running[thread][top].start: return
  inc g.running[thread][top].input
  if not isMine: return
  var low = 0            # the number of calls that began before that time
  var high = top
  while low < high:
    let middle = (low + high) div 2
    if g.running[thread][middle].start <= time: low = middle + 1
    else: high = middle
  if low > 0: dec g.running[thread][low - 1].input

proc access*(g: var Growth; thread: int; p: Pointer; base: uint64; size, whole: int; write: bool) =
  ## `size` bytes at `p`. The allocation begins at `base` and has `whole` bytes.
  if size <= 0 or p.prov == NoAlloc: return
  knowThread g, thread
  let s = addr shadowOf(g, int(p.prov), base, whole)
  let first = int(p.address - base) shr 3
  let last = min((int(p.address - base) + size - 1) shr 3, s.count - 1)
  let fromOutside = g.outside and write
  let now = if fromOutside: 0'u64 else: stamp(g, thread)
  for i in first .. last:
    if not write: readFirst g, thread, (if s.cells[i] != 0'u64: s.cells[i] else: s.born)
    s.cells[i] = now
  if fromOutside: s.born = 0'u64
  if last > first + 1: g.moved[thread] += int64(last - first + 1)

# What it tells

proc fit(points: seq[Point]; power: float): Fit =
  ## Least squares of the relative errors.
  var w, x, y, xx, xy = 0.0
  for p in points:
    let weight = 1.0 / (p.costs * p.costs)
    let a = pow(p.input, power)
    w += weight
    x += weight * a
    y += weight * p.costs
    xx += weight * a * a
    xy += weight * a * p.costs
  let d = w * xx - x * x
  if d <= 0.0: return Fit(power: power, error: 1e9)
  let b = (w * xy - x * y) / d
  let a = (y - b * x) / w
  if b <= 0.0: return Fit(power: power, error: 1e9)
  var error = 0.0
  for p in points:
    let e = (a + b * pow(p.input, power) - p.costs) / p.costs
    error += e * e
  result = Fit(power: power, error: sqrt(error / float(points.len)))

const
  LeastPoints = 6        ## different sizes
  LeastSpan = 4.0        ## the largest input against the smallest one
  LeastCosts = 1000.0
  LeastPower = 1.4       ## n log n is below it
  LeastRise = 2.0
  MostError = 0.3
  MostPower = 4.0

proc best(points: seq[Point]): Fit =
  result = fit(points, 0.5)
  var power = 0.6
  while power < MostPower + 0.05:
    let next = fit(points, power)
    if next.error < result.error: result = next
    power += 0.1

proc isFaster(points: seq[Point]; clearly: float; power: var float): bool =
  ## Than a straight line, whose error must be larger by the factor `clearly`.
  let f = best(points)
  power = f.power
  result = f.power >= LeastPower and f.error <= MostError and fit(points, 1.0).error >= clearly * f.error + 0.02

proc byInput(a, b: Point): int = cmp(a.input, b.input)

proc pointsOf(g: Grown): seq[Point] =
  result = @[]
  for key, p in pairs(g.points):
    if p.input > 0.0 and p.costs > 0.0:
      result.add Point(count: p.count, input: p.input / float(p.count), costs: p.costs / float(p.count))
  sort result, byInput

proc judge(g: Grown; f: var Finding; enough: var bool): bool =
  let points = pointsOf(g)
  let n = points.len
  enough = n >= LeastPoints and points[n-1].input >= LeastSpan * points[0].input
  if not enough or points[n-1].costs < LeastCosts: return false
  # The costs for each cell of the input have to grow too, not only some fixed costs to end.
  if points[n-1].costs / points[n-1].input < LeastRise * points[0].costs / points[0].input: return false
  f.small = int(points[0].input + 0.5)
  f.smallCosts = int(points[0].costs + 0.5)
  # One call that differs from all others looks like a power too, and so do costs that only begin to grow at some size.
  # So the larger half has to show the same, and all without the largest one.
  var half: seq[Point] = @[]
  var others = points
  discard others.pop()
  for i in n - max(n div 2, 4) ..< n: half.add points[i]
  var power = 0.0
  result = isFaster(half, 1.5, power) and isFaster(others, 1.5, power) and isFaster(points, 2.0, f.power)

proc byPower(a, b: Finding): int =
  result = cmp(b.power, a.power)
  if result == 0: result = cmp(a.id, b.id)

proc isExplained(g: Growth; id: int; flagged: seq[bool]): bool =
  ## Most of the costs are those of one call that it makes, and that one is in the list. Procs that call each other in
  ## a circle do not explain each other.
  var at = id
  for _ in 0 .. g.grown.len:
    let next = int(g.grown[at].worstId)
    if next < 0 or next == at or not flagged[next] or 10 * g.grown[at].worst < 8 * g.grown[at].top: return at != id
    if next == id: return false
    at = next
  result = false

proc find(g: Growth; checked, enough: var int): seq[Finding] =
  result = @[]
  var all: seq[Finding] = @[]
  var flagged = newSeq[bool](g.grown.len)
  for i in 0 ..< g.grown.len:
    if not g.procs[i].isOwn or g.grown[i].calls == 0: continue
    inc checked
    var isEnough = false
    var f = Finding(id: i, power: 0.0, small: 0, smallCosts: 0)
    if judge(g.grown[i], f, isEnough):
      flagged[i] = true
      all.add f
    if isEnough: inc enough
  for f in all:
    if not isExplained(g, f.id, flagged): result.add f
  sort result, byPower

proc nameOf(p: Called): string = (if p.name.len > 0: printable(p.name) else: "top level")

proc place(pos: SrcPos): string = shortFile(pos.file) & "(" & $pos.line & ")"

proc powerText(x: float): string =
  ## In halves. More would say too much about a few calls.
  let text = formatFloat(float(int(2.0 * x + 0.5)) / 2.0, ffDecimal, 1)
  result = "n^" & (if text.endsWith(".0"): text.substr(0, text.len - 3) else: text)

proc column(s: string; width: int): string = repeat(' ', max(width - s.len, 1)) & s

proc table(g: Growth; found: seq[Finding]; checked, enough: int): string =
  const Shown = 10
  let of1 = "of " & plural(checked, "proc") & ", " & $enough & " had calls with enough different inputs"
  if found.len == 0: return "lengi: no proc has steps that grow clearly faster than its input. " &
    of1.capitalizeAscii() & "\n"
  result = "lengi: procs whose steps grow faster than their input, " & of1 & "\n" &
    "   growth    calls   small input -> steps    largest input -> steps  proc\n"
  for i in 0 ..< min(found.len, Shown):
    let f = found[i]
    let own = g.grown[f.id]
    result.add column(powerText(f.power), 9) & column($own.calls, 9) & column($f.small, 13) & column($f.smallCosts, 12) &
      column($own.largest, 14) & column($own.largestCosts, 12) & "  " & nameOf(g.procs[f.id]) & " at " & place(g.procs[f.id].pos)
    if own.place.file.len > 0: result.add ", called from " & place(own.place)
    result.add "\n"
  if found.len > Shown: result.add "  " & plural(found.len - Shown, "more proc") & "\n"

proc json(g: Growth; found: seq[Finding]; checked, enough: int): string =
  result = "{\"kind\":\"growth\",\"checked\":" & $checked & ",\"enough\":" & $enough & ",\"procs\":["
  for i in 0 ..< found.len:
    let f = found[i]
    let own = g.grown[f.id]
    result.add (if i > 0: ",{\"proc\":" else: "{\"proc\":")
    addJson result, nameOf(g.procs[f.id])
    result.add ",\"file\":"
    addJson result, g.procs[f.id].pos.file
    result.add ",\"line\":" & $g.procs[f.id].pos.line & ",\"power\":" & formatFloat(f.power, ffDecimal, 1) & ",\"calls\":" &
      $own.calls & ",\"small\":[" & $f.small & "," & $f.smallCosts & "],\"large\":[" & $own.largest & "," &
      $own.largestCosts & "],\"caller\":"
    addJson result, own.place.file
    result.add ",\"callerLine\":" & $own.place.line & "}"
  result.add "]}\n"

proc printGrowth*(g: Growth; style: Style) =
  var checked, enough = 0
  let found = find(g, checked, enough)
  writeMessage(if style.json: json(g, found, checked, enough) else: table(g, found, checked, enough))
