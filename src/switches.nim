## The choices of a run with threads, written down so that they can be repeated and left out one by one. shortest.nim
## finds out which of them an error needs.
##
## Without a choice the run goes the usual way: a thread runs until it waits or ends, then the next one has its turn, a
## load gives the newest value, and so on. A `Choice` is where the run left that way. Its place is a number that belongs
## to the thread alone, so it stays the same when the choices of other threads are left out.
##
## With seeds the place is the number of steps and atomic operations of the thread, see `placeOf` in threads.nim. With
## --all-orders it is the number of its events, see `choose` in orders.nim, and the thread is the one that ran before.

import std / [tables, strutils, parseutils]
import platform

type
  ChoiceKind* = enum
    OnStop = "s",       ## the thread is stopped at a jump or a call. The value is the next thread
    OnAtomic = "a",     ## the same before an atomic operation
    OnTurn = "t",       ## the same where it waits, ends or lets others run
    OnValue = "v",      ## an atomic operation has its place that many stores before the newest one
    OnFail = "f",       ## a weak compare-exchange fails without a reason
    OnWake = "k",       ## which of the waiting threads is woken
    OnPick = "p"        ## one of several results of an operation, with --all-orders

  Choice* = object
    thread*, place*, round*: int      ## `round`: how many choices of this kind came before at the same place
    kind*: ChoiceKind
    value*: int

  Way* = enum
    BySeed, Recorded, Followed

  Notes* = object
    ## Between the process that runs the program and the one that has started it.
    count*: int
    steps*: int64
    isFound*: bool        ## a search has left them
    list*: array[200_000, Choice]

  NotesPtr* = nil ptr Notes

  Asked = object
    place, round: array[ChoiceKind, int]

  Plan* = object
    way*: Way
    isOdd*: bool              ## the last choice was not the usual one
    notes: NotesPtr
    values: Table[string, int]
    stops: seq[seq[int]]      ## by thread the places of `OnStop`, rising
    passed: seq[int]          ## how many of them are over
    asked: seq[Asked]

const MostNotes = 200_000

proc cMmap(address: nil pointer; size: uint; prot, flags, fd: int32; offset: int): nil pointer {.
  importc: "mmap", header: "<sys/mman.h>".}

proc sharedNotes*(): NotesPtr =
  ## nil when there is no memory.
  const
    ReadWrite = 3'i32
    SharedAnonymous = int32(MapAnonymous or 1)
  let p = cMmap(nil, uint(sizeof(Notes)), ReadWrite, SharedAnonymous, -1'i32, 0)
  result = if cast[int](p) == -1: nil else: cast[NotesPtr](p)

proc isFull*(n: Notes): bool = n.count > MostNotes

proc placeText(c: Choice): string =
  result = $c.thread & "." & $c.place
  if c.round > 0: result.add "." & $c.round
  result.add $c.kind

proc text*(choices: openArray[Choice]): string =
  ## Such as `1.120a2,2.7v1`: thread 1 stops before its atomic operation at place 120 and thread 2 goes on, and so on.
  result = ""
  for c in choices:
    if result.len > 0: result.add ","
    result.add placeText(c) & $c.value
  if result.len == 0: result = "first"

proc parseChoice(s: string; dest: var Choice): bool =
  var numbers = [0, 0, 0, 0]
  var at = 0
  var n = 0
  dest = Choice(thread: 0, place: 0, round: 0, kind: OnStop, value: 0)
  while true:
    let digits = parseInt(s, numbers[n], at)
    if digits == 0 or numbers[n] < 0: return false
    at += digits
    inc n
    if at >= s.len or s[at] != '.' or n == 3: break
    inc at
  if n < 2 or at >= s.len: return false
  result = false
  for k in low(ChoiceKind) .. high(ChoiceKind):
    if $k == $s[at]:
      dest.kind = k
      result = true
  inc at
  if not result or at >= s.len or s[at] notin {'0'..'9'}: return false
  let digits = parseInt(s, numbers[3], at)
  dest.thread = numbers[0]
  dest.place = numbers[1]
  dest.round = numbers[2]
  dest.value = numbers[3]
  result = digits > 0 and at + digits == s.len and dest.thread < 100_000

proc parseChoices*(text: string; dest: var seq[Choice]): bool =
  dest = @[]
  if text == "first": return true
  result = true
  for part in split(text, ','):
    var c = default(Choice)
    if not parseChoice(part, c): return false
    dest.add c

proc initPlan*(notes: NotesPtr): Plan =
  ## Without `notes` nothing is written down.
  Plan(way: (if notes == nil: BySeed else: Recorded), isOdd: false, notes: notes, values: initTable[string, int](),
       stops: @[], passed: @[], asked: @[])

proc grow(p: var Plan; thread: int) =
  while p.stops.len <= thread:
    p.stops.add @[]
    p.passed.add 0
    var a = default(Asked)
    for k in low(ChoiceKind) .. high(ChoiceKind): a.place[k] = -1
    p.asked.add a

proc follow*(p: var Plan; choices: openArray[Choice]) =
  p.way = Followed
  for c in choices:
    p.values[placeText(c)] = c.value
    if c.kind != OnStop: continue
    grow p, c.thread
    p.stops[c.thread].add c.place
    var i = p.stops[c.thread].len - 1
    while i > 0 and p.stops[c.thread][i-1] > c.place:
      p.stops[c.thread][i] = p.stops[c.thread][i-1]
      dec i
    p.stops[c.thread][i] = c.place

proc note(p: Plan; c: Choice) =
  let n = p.notes
  if n == nil: return
  if n.count < MostNotes: n.list[n.count] = c
  if n.count <= MostNotes: inc n.count

proc note*(n: var Notes; choices: openArray[Choice]) =
  n.isFound = true
  n.count = min(choices.len, MostNotes)
  for i in 0 ..< n.count: n.list[i] = choices[i]

proc choices*(n: Notes): seq[Choice] =
  result = @[]
  for i in 0 ..< min(n.count, MostNotes): result.add n.list[i]

proc isOn*(p: Plan): bool = p.way != BySeed

proc leave*(p: var Plan) = p.notes = nil
  ## In a process that the program has made with `fork`.

proc noteSteps*(p: Plan; steps: int64) =
  let n = p.notes
  if n != nil: n.steps = steps

proc choose*(p: var Plan; thread, place: int; kind: ChoiceKind; usual, bySeed: int): int =
  ## What happens now. `bySeed` counts unless the run follows a plan.
  if p.way == BySeed: return bySeed
  grow p, thread
  if p.asked[thread].place[kind] == place: inc p.asked[thread].round[kind]
  else:
    p.asked[thread].place[kind] = place
    p.asked[thread].round[kind] = 0
  var c = Choice(thread: thread, place: place, round: p.asked[thread].round[kind], kind: kind, value: bySeed)
  if p.way == Followed: c.value = p.values.getOrDefault(placeText(c), usual)
  p.isOdd = c.value != usual
  if p.isOdd: note p, c
  result = c.value

proc stopsBefore*(p: Plan; thread, place: int): bool =
  ## The plan stops the thread before this atomic operation.
  p.values.hasKey(placeText(Choice(thread: thread, place: place, round: 0, kind: OnAtomic, value: 0)))

proc nextStop*(p: var Plan; thread, place: int): int =
  ## The next place after this one where the plan stops the thread at a jump or a call, or -1.
  grow p, thread
  while p.passed[thread] < p.stops[thread].len and p.stops[thread][p.passed[thread]] <= place: inc p.passed[thread]
  result = if p.passed[thread] < p.stops[thread].len: p.stops[thread][p.passed[thread]] else: -1
