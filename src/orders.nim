## All orders of the threads, for `--all-orders`.
##
## Only the operations through which threads influence each other are `Point`s: atomic operations, locks, wake-ups, the
## start and end of threads, and calls that reach the outside. Before each of them the scheduler chooses which thread
## goes on. Other accesses need no choice, because two of them in different threads without an order between them are
## a data race, and that is reported in every order that has the same points in the same sequence.
##
## The process that comes to the first point stays there. For every order it starts a child with `fork`, which gets a
## plan for its first choices and decides the rest itself: the running thread goes on while it can. The child writes its
## points into memory that both share. From them the parent finds the next plan, depth first.
##
## Two points in different threads depend on each other when they touch the same bytes and one of them writes. The
## others can be exchanged without a difference, so one order of them is enough. The method is the dynamic partial
## order reduction of Flanagan and Godefroid with sleep sets and the source sets of Abdulla and others: for every point
## the earlier ones are searched that depend on it and do not have to come first. There a thread gets a try too that can
## lead to the other order (`addTries`). A thread in the sleep set of a state was tried before, and nothing that it
## depends on has happened since.
##
## With `bound` at 0 or more there is no such reduction, because the two together would lose orders. Every thread is
## tried at every point, as long as the order has at most that many switches away from a thread that could go on. With a
## high number these are all orders one by one, which the tests compare with the reduced search.
##
## A second kind of choice is a `Pick` between several results of one operation: which older value an atomic load
## gives, which of the waiting threads is woken. All of them are tried.

import std / [syncio, strutils, tables, monotimes]
import platform, messages, capture, values, signals, switches

type
  Role* = enum
    Touches, Acquires, Releases   ## of a lock, which nobody can acquire just before it is released

  Need* = enum
    ## What has to be true before the thread can go on.
    NoNeed, FreeLock, FreeMutex, NoWriter, NoOwner, ThreadEnded

  Area* = object
    lo*, hi*: uint64             ## without `hi`, nothing if they are equal
    writes*: bool

  Point* = object
    first*, second*: Area
    role*: Role                  ## for `first`
    need*: Need                  ## about `first.lo`
    prov*: AllocId               ## of `first.lo`
    strong*, fence*: bool        ## sequentially consistent, these also depend on fences

  Event = object
    ## One choice of an order.
    point: Point
    isPick: bool
    failed: bool                 ## the operation has not written, for example a compare-exchange
    same: bool                   ## it has stored the value that was there already
    thread: int32
    cause: int32                 ## the event that created or woke the thread before that, or -1
    chosen, options: int32       ## of a pick
    switches: int32              ## away from a thread that could go on, before this event
    enabled: uint64              ## the threads that could go on, one bit for each
    idle: uint64                 ## that wait in a loop for a change, see `Loop`
    sleeping: uint64             ## the sleep set

  RunEnd = enum
    Crashed, Finished, Redundant, TooLong, WaitsOutside

  Hole* = enum
    ## What makes other results possible although all orders were tried.
    UsesFiles = "files or sockets", UsesClock = "the clock", UsesRandom = "random numbers",
    OldStores = "atomic values older than 16 stores",
    OldStrict = "values older than 32 sequentially consistent operations or fences",
    OpenFiles = "files used before the program had threads, all orders share them",
    AfterTheEnd = "threads of the library after the end of the program"

  Shared = object
    ## Between the parent and the child that runs.
    planned: int32
    sleepAt: int32               ## the last planned event that is no pick, `sleeping` is for the state before it
    sleeping: uint64
    count: int32                 ## of events
    ending: RunEnd
    allChoices: bool             ## see `choicesSince`
    cut: bool                    ## an error stopped threads that could have done more
    holes: set[Hole]
    waiting: uint64              ## the threads with a point that did not come to its turn
    points: array[64, Point]
    cause: array[64, int32]
    plan: array[20000, int32]    ## a thread or the number of an option
    events: array[20000, Event]

  SharedPtr = ptr Shared

  Node = object
    ## An event of the order that ran last, with what is left to try there.
    e: Event
    clock: seq[int32]            ## by thread the number of its events that have to come before this one
    tries, done, sleeping: uint64

  Search = object
    nodes: seq[Node]
    orders, redundant: int
    tooLong, outside, changed: bool
    unknown: bool                ## an order ended without a result that counts
    holes: set[Hole]

  Outcome = object
    text: string
    orders: int
    example: string

  Mode* = enum
    Off, Replay, Explore

  OrderSettings* = object
    mode*: Mode
    seconds*: int                ## 0: no limit
    bound*: int                  ## -1: with reduction
    outcomes*: bool              ## show all results instead of the first error
    plan*: string                ## for `Replay`, see `orderText`
    notes*: NotesPtr             ## `Explore` leaves the choices of the order that failed there

  Where* = enum
    Running, AtPoint, Suspended, Over

  Loop* = object
    ## Finds out that a thread waits in a loop. When it comes back to the same place with the same local state, has
    ## written nothing and has read only the newest values, then it can do nothing but the same again until one of
    ## the values it has read changes. The state is kept after 1, 2, 4... reads, so a loop of any length is found.
    state: seq[Scalar]
    left, length: int            ## reads until the state is kept again
    reads: seq[Area]
    written*: seq[AllocId]       ## by plain stores
    stale: bool                  ## a read gave an old value
    progress*: bool              ## something changed that `state` does not show
    changed: bool                ## one of `reads` has a new value
    idle: bool
    newest: bool                 ## no old values any more, the thread would go round for ever

  Orders* = object
    mode*: Mode
    settings: OrderSettings
    shared: SharedPtr
    started*: bool               ## the first point was reached
    isChild: bool
    granted*: bool               ## the running thread has its turn, the operation comes now
    usesFilesFirst: bool
    stuck*: bool                 ## the error is a deadlock, nobody could go on
    ended*: bool                 ## the program is over, the remaining threads go on for as long as they can
    last: int32                  ## the thread of the last event, or -1
    row: int                     ## turns of `last` without a break
    switches: int32
    sleeping: uint64
    plan*: Plan                  ## of `Replay`
    turns: seq[int]              ## by thread
    where*: seq[Where]           ## by thread, as all of these
    points*: seq[Point]
    ready, cause: seq[int32]
    loops*: seq[Loop]
    results*: seq[Scalar]        ## of threads that are at their end
    flaky: seq[int]              ## the weak compare-exchanges that failed without a reason

const
  MostEvents = 20000
  MostThreads = 64
  Patience = 100                 ## turns in a row
  NotAll* = 104                  ## exit code
  # areas that are no memory of the program, whose addresses are higher
  Creation* = 1'u64
  TheOutside* = 2'u64
  TheEnd* = 3'u64
  EndOf* = 0x100'u64             ## plus the number of the thread
  Unfinished* = 0x200'u64        ## the same for threads that the program should join

proc cSeek(fd: int32; offset: int; whence: int32): int {.importc: "lseek", header: "<unistd.h>".}
proc cWrite(fd: int32; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc cFlush(f: nil pointer): int32 {.importc: "fflush", header: "<stdio.h>".}
proc cExitNow(code: int32) {.importc: "_exit", header: "<unistd.h>".}
proc cMmap(address: nil pointer; size: uint; prot, flags, fd: int32; offset: int): nil pointer {.
  importc: "mmap", header: "<sys/mman.h>".}

# --- points

proc area*(lo: uint64; size: int; writes: bool): Area {.inline.} =
  Area(lo: lo, hi: lo + uint64(size), writes: writes)

proc nowhere*(): Area {.inline.} = Area(lo: 0'u64, hi: 0'u64, writes: false)

proc point*(first: Area; second = nowhere(); role = Touches; need = NoNeed; prov = NoAlloc; strong = false;
            fence = false): Point =
  Point(first: first, second: second, role: role, need: need, prov: prov, strong: strong, fence: fence)

proc overlap(a, b: Area): bool {.inline.} = a.lo < b.hi and b.lo < a.hi

proc conflict(a, b: Area): bool {.inline.} = (a.writes or b.writes) and overlap(a, b)

proc isLocal*(p: Point): bool {.inline.} =
  ## No other thread notices it.
  p.first.lo == p.first.hi and p.second.lo == p.second.hi and not p.fence

proc fencesMeet(a, b: Point): bool {.inline.} = a.fence and (b.fence or b.strong) or b.fence and a.strong

proc depend*(a, b: Point): bool =
  ## Two loads with sequential consistency do, because the first one limits what the other can still see.
  conflict(a.first, b.first) or conflict(a.first, b.second) or conflict(a.second, b.first) or
    conflict(a.second, b.second) or fencesMeet(a, b) or a.strong and b.strong and overlap(a.first, b.first)

proc neverMeet(a, b: Role): bool {.inline.} = a == Releases and b == Acquires or a == Acquires and b == Releases

proc race(a, b: Point): bool =
  ## They depend on each other, and there may be a state where both could be next.
  if not neverMeet(a.role, b.role): return depend(a, b)
  result = conflict(a.first, b.second) or conflict(a.second, b.first) or conflict(a.second, b.second) or
    fencesMeet(a, b)

proc happened(e: Event): Point =
  ## What the operation did in the end.
  result = e.point
  if e.failed: result.first.writes = false

proc samePoint(a, b: Point): bool =
  a.first.lo == b.first.lo and a.first.hi == b.first.hi and a.second.lo == b.second.lo and a.role == b.role and
    a.first.writes == b.first.writes

proc bit(thread: int32): uint64 {.inline.} = 1'u64 shl uint64(thread)

proc has(mask: uint64; thread: int32): bool {.inline.} = (mask and bit(thread)) != 0'u64

proc lowest(mask: uint64): int32 =
  result = 0'i32
  while not has(mask, result): inc result

proc following(thread: int32; mask: uint64): int32 =
  ## The next thread of the mask, after the last one comes the first.
  let above = mask and not (bit(thread) or (bit(thread) - 1'u64))
  result = lowest(if above != 0'u64: above else: mask)

proc usual(last: int32; enabled: uint64): int32 =
  ## The thread that goes on if nothing else is said.
  if last >= 0'i32 and has(enabled, last): last else: lowest(enabled)

# --- the search

proc seenBy(clock: seq[int32]; thread, event: int32): bool {.inline.} =
  int(thread) < clock.len and clock[int(thread)] > event

proc learn(clock: var seq[int32]; other: seq[int32]) =
  while clock.len < other.len: clock.add 0'i32
  for i in 0 ..< other.len: clock[i] = max(clock[i], other[i])

proc lastOf(s: Search; thread: int32; before: int): int32 =
  ## The last event of a thread.
  result = int32(before) - 1'i32
  while result >= 0'i32 and (s.nodes[int(result)].e.isPick or s.nodes[int(result)].e.thread != thread): dec result

proc clockBefore(s: Search; previous, cause: int32): seq[int32] =
  ## What has to come before the next point of a thread, whatever that is.
  result = @[]
  if previous >= 0'i32: learn result, s.nodes[int(previous)].clock
  if cause >= 0'i32: learn result, s.nodes[int(cause)].clock

proc firstThreads(s: Search; i: int; p: Point; thread: int32; clock: seq[int32]; now: int): uint64 =
  ## Leave out event `i` and all that comes after it for a reason. Which threads can begin what is left up to `p`, the
  ## point of `thread` at `now`, so that the rest can follow? `clock` is what has to come before `p` in its own thread.
  result = 0'u64
  var left: seq[int32] = @[]
  var met = 0'u64            # threads with an event in `left`
  let own = s.nodes[i].e.thread
  for k in i + 1 .. now:
    let q = if k == now: thread else: s.nodes[k].e.thread
    if k < now and (s.nodes[k].e.isPick or seenBy(s.nodes[k].clock, own, int32(i))): continue
    var free = not has(met, q)
    for j in left:
      let r = s.nodes[int(j)].e.thread
      free = free and not (if k < now: seenBy(s.nodes[k].clock, r, j)
                           else: seenBy(clock, r, j) or depend(happened(s.nodes[int(j)].e), p))
    if free: result = result or bit(q)
    met = met or bit(q)
    left.add int32(k)

proc tryBefore(s: var Search; i: int; p: Point; thread: int32; clock: seq[int32]; now: int) =
  ## Event `i` races with the point where `thread` is at event `now`. So the other order has to be tried: at `i` one of
  ## the threads goes on that can lead to it.
  let enabled = s.nodes[i].e.enabled
  let first = firstThreads(s, i, p, thread, clock, now)
  if (first and s.nodes[i].tries) != 0'u64: return
  if has(first and s.nodes[i].e.idle, thread): return   # it has read the value before the change already
  let able = first and enabled
  let next = if able == 0'u64: enabled elif has(able, thread): bit(thread) else: bit(lowest(able))
  s.nodes[i].tries = s.nodes[i].tries or next

proc addTries(s: var Search; p: Point; thread, cause: int32; now: int) =
  ## For a thread that was at the point `p` when event `now` came.
  let clock = clockBefore(s, lastOf(s, thread, now), cause)
  var known = clock          # and what comes before `p` because of the races that were found
  for i in countdown(now - 1, 0):
    if s.nodes[i].e.isPick or s.nodes[i].e.thread == thread or seenBy(known, s.nodes[i].e.thread, int32(i)): continue
    if not race(happened(s.nodes[i].e), p): continue
    tryBefore s, i, p, thread, clock, now
    if p.need == NoNeed: learn known, s.nodes[i].clock     # else the thread may not have been able to go on there

proc allowed(e: Event; last: int32; bound: int): uint64 =
  ## For the search without reduction: the threads that the bound on switches allows.
  let free = last < 0'i32 or not has(e.enabled, last)
  if free or int(e.switches) < bound: e.enabled else: bit(last)

proc addNode(s: var Search; i: int; e: Event; bound: int) =
  ## `e` is the event `i` of the order that just ran.
  var clock: seq[int32] = @[]
  if bound < 0 and not e.isPick:
    clock = clockBefore(s, lastOf(s, e.thread, i), e.cause)
    let p = happened(e)
    for k in 0 ..< i:
      if not s.nodes[k].e.isPick and depend(happened(s.nodes[k].e), p): learn clock, s.nodes[k].clock
    while clock.len <= int(e.thread): clock.add 0'i32
    clock[int(e.thread)] = int32(i) + 1'i32
  if i < s.nodes.len:
    s.nodes[i].e = e
    s.nodes[i].clock = clock
    return
  var tries = bit(e.thread)
  if bound >= 0 and not e.isPick:
    var last = int32(i) - 1'i32
    while last >= 0'i32 and s.nodes[int(last)].e.isPick: dec last
    tries = allowed(e, (if last < 0'i32: -1'i32 else: s.nodes[int(last)].e.thread), bound)
  s.nodes.add Node(e: e, clock: clock, tries: tries, done: bit(e.thread), sleeping: e.sleeping)

proc repeated(s: Search; i: int; e: Event): bool =
  ## The child has made the choice `i` in the state where the parent expects it.
  let old = s.nodes[i].e
  if e.isPick != old.isPick or e.thread != old.thread: return false
  result = if e.isPick: e.options == old.options and e.chosen == old.chosen else: e.enabled == old.enabled

proc learnRun(s: var Search; shared: SharedPtr; bound: int): bool =
  ## Takes over the order that has just run. False if it did not follow its plan.
  ## After an error nobody knows what the other threads would have done, so then nothing on the way is left out.
  let count = int(shared[].count)
  let planned = int(shared[].planned)
  result = false
  if count < planned: return
  for i in 0 ..< planned:
    let e = shared[].events[i]
    if not repeated(s, i, e): return
    if i < planned - 1 and not samePoint(e.point, s.nodes[i].e.point): return
  for i in max(planned - 1, 0) ..< count:
    let e = shared[].events[i]
    addNode s, i, e, bound
    if bound < 0 and not e.isPick: addTries s, e.point, e.thread, e.cause, i
  if bound < 0:
    for t in 0 ..< MostThreads:
      if has(shared[].waiting, int32(t)):
        addTries s, shared[].points[t], int32(t), shared[].cause[t], count
    if shared[].cut:
      for i in 0 ..< s.nodes.len:
        if not s.nodes[i].e.isPick: s.nodes[i].tries = s.nodes[i].tries or s.nodes[i].e.enabled
  result = true

proc nextPlan(s: var Search; shared: SharedPtr): bool =
  ## The deepest choice that has something left. False when everything was tried.
  while s.nodes.len > 0:
    let i = s.nodes.len - 1
    if s.nodes[i].e.isPick:
      if s.nodes[i].e.chosen + 1'i32 < s.nodes[i].e.options:
        s.nodes[i].e.chosen += 1'i32
        break
    else:
      let left = s.nodes[i].tries and not (s.nodes[i].done or s.nodes[i].sleeping)
      if left != 0'u64:
        s.nodes[i].e.thread = lowest(left)
        s.nodes[i].done = s.nodes[i].done or bit(s.nodes[i].e.thread)
        break
    discard s.nodes.pop()
  result = s.nodes.len > 0
  shared[].planned = int32(s.nodes.len)
  shared[].sleepAt = -1'i32
  for i in 0 ..< s.nodes.len:
    let isPick = s.nodes[i].e.isPick
    let thread = s.nodes[i].e.thread
    shared[].plan[i] = if isPick: s.nodes[i].e.chosen else: thread
    if not isPick:
      shared[].sleepAt = int32(i)
      shared[].sleeping = s.nodes[i].sleeping or (s.nodes[i].done and not bit(thread))

proc choicesOf(shared: SharedPtr): seq[Choice] =
  ## Those that are not the usual ones.
  result = @[]
  var last = -1'i32
  var turns = default(array[MostThreads, int])
  var picks = 0
  for i in 0 ..< int(shared[].count):
    let e = shared[].events[i]
    let before = max(last, 0'i32)
    var c = Choice(thread: int(before), place: turns[before], round: 0, kind: OnTurn, value: int(e.thread))
    if e.isPick:
      c.kind = OnPick
      c.round = picks
      c.value = int(e.chosen)
      inc picks
    if c.value != (if e.isPick: 0 else: int(usual(last, e.enabled))): result.add c
    if e.isPick: continue
    last = e.thread
    inc turns[last]
    picks = 0

proc orderText(shared: SharedPtr): string =
  ## The choices as text, see switches.nim. The word `all` at the end belongs to the search without reduction, where some
  ## operations have more options.
  result = text(choicesOf(shared))
  if shared[].allChoices: result.add ",all"

proc orderText*(o: Orders): string =
  ## Of the running process, for a report.
  if o.mode == Off or not o.started: "" else: orderText(o.shared)

proc parseOrder*(text: string; dest: var seq[Choice]): bool =
  parseChoices((if text.endsWith(",all"): text.substr(0, text.len - 5) else: text), dest)

proc isOrder*(text: string): bool =
  var choices: seq[Choice] = @[]
  result = parseOrder(text, choices)

proc put(fd: int32; s: string) =
  var s = s
  var done = 0
  while done < s.len:
    let n = cWrite(fd, cast[pointer](cast[uint](s.toCString) + uint(done)), s.len - done)
    if n <= 0: return
    done += n

proc say(s: string) = writeMessage "lengi: " & s & "\n"

proc firstLine(s: string): string =
  let at = s.find('\n')
  if at < 0: s else: s.substr(0, at - 1)

proc describe(ending: Ending; output, err: string): string =
  result = if ending.finding != NothingFound: firstLine(err) & "\n" else: "exit code " & $ending.code & "\n"
  result.add output

proc note(list: var seq[Outcome]; text, example: string) =
  for i in 0 ..< list.len:
    if list[i].text == text:
      inc list[i].orders
      return
  list.add Outcome(text: text, orders: 1, example: example)

proc holesText(holes: set[Hole]): string =
  result = ""
  for h in low(Hole) .. high(Hole):
    if h in holes:
      if result.len > 0: result.add ", "
      result.add $h

proc conclude(s: Search; settings: OrderSettings; complete: bool) =
  ## What the search has shown, when no order failed.
  let ending = if settings.outcomes: "" else: " without an error"
  if complete:
    var limit = ""
    if settings.bound == 1: limit = " with at most 1 forced switch"
    elif settings.bound >= 0: limit = " with at most " & $settings.bound & " forced switches"
    if s.orders == 1: say "the only order of the threads" & limit & " was tried" & ending
    else: say "all " & $s.orders & " orders of the threads" & limit & " were tried" & ending
  else:
    say "NOT all orders were tried, an error is still possible. " & plural(s.orders, "order") & " ran" & ending
    if s.changed: say "the search stopped, because the program did something else in the same order"
    elif s.outside: say "some orders wait for something outside of the program"
    elif s.unknown: say "some orders need something that is not supported, or lengi itself failed"
    elif s.tooLong: say "some orders did not come to an end"
    else: say "the time limit is " & plural(settings.seconds, "second")
  if s.holes != {}: say "not covered: " & holesText(s.holes)

proc leaveSearch(ending: Ending) =
  writeVerdict ending
  quit ending.code

proc explore(o: var Orders) =
  ## Comes back only in the children.
  let settings = o.settings
  let shared = o.shared
  discard cFlush(nil)       # otherwise every order would write what is in the buffers
  let input = max(cSeek(0'i32, 0, 1'i32), 0)
  let start = ticks(getMonoTime())
  var s = Search(nodes: @[], orders: 0, redundant: 0, tooLong: false, outside: false, changed: false,
                 unknown: false, holes: {})
  var outcomes: seq[Outcome] = @[]
  var complete = true
  var last = ""
  var lastErr = ""
  s.holes = shared[].holes
  if o.usesFilesFirst: s.holes.incl OpenFiles
  shared[].planned = 0'i32
  shared[].sleepAt = -1'i32
  while true:
    discard cSeek(0'i32, input, 0'i32)
    shared[].count = 0'i32
    shared[].ending = Crashed
    shared[].cut = false
    shared[].holes = {}
    shared[].waiting = 0'u64
    var c = default(Capture)
    var ending = default(Ending)
    var problem = startCapture(c)
    if problem.len == 0 and c.pid == 0'i32:
      o.isChild = true
      renewStderr()
      catchStops()
      return
    if problem.len == 0: problem = endCapture(c, ending)
    if problem.len > 0:
      say problem
      quit 2
    let stop = passedStop()
    if stop != 0'i32:
      say "stopped during order " & $(s.orders + 1)
      discard show(c)
      endBy stop
    let how = shared[].ending
    s.holes = s.holes + shared[].holes
    if how == Redundant: inc s.redundant
    elif how == TooLong: s.tooLong = true
    elif how == WaitsOutside: s.outside = true
    else:
      inc s.orders
      s.unknown = s.unknown or how == Crashed or ending.finding == UnsupportedFound
      last = outputOf(c)
      lastErr = errorsOf(c)
      if settings.outcomes: note outcomes, describe(ending, last, lastErr), orderText(shared)
      elif ending.code != 0:
        let ends = if ending.finding != NothingFound: " fails" else: " ends with exit code " & $ending.code
        say "order " & $s.orders & ends &
          ", repeat it with --order:" & orderText(shared)
        put 1'i32, last
        put 2'i32, lastErr
        let kept = settings.notes
        if kept != nil: note kept[], choicesOf(shared)
        leaveSearch ending
    close c
    if not learnRun(s, shared, settings.bound):
      s.changed = true
      complete = false
      break
    if not nextPlan(s, shared): break
    if settings.seconds > 0 and ticks(getMonoTime()) - start >= int64(settings.seconds) * 1_000_000_000'i64:
      complete = false
      break
  complete = complete and not (s.tooLong or s.outside or s.unknown)
  if settings.outcomes:
    for x in outcomes:
      say plural(x.orders, "order") & ", for example --order:" & x.example & ": " & x.text
  else:
    put 1'i32, last
    put 2'i32, lastErr
  conclude s, settings, complete
  leaveSearch Ending(code: (if complete: 0 else: NotAll), finding: NothingFound)

# --- the process that runs an order

proc initOrders*(settings: OrderSettings): Orders =
  result = Orders(mode: settings.mode, settings: settings, shared: cast[SharedPtr](0), started: false, isChild: false,
                  granted: false, usesFilesFirst: false, stuck: false, ended: false,
                  last: -1'i32, row: 0, switches: 0'i32, sleeping: 0'u64,
                  plan: initPlan(nil), turns: @[], where: @[], points: @[], ready: @[], cause: @[], loops: @[],
                  results: @[], flaky: @[])
  if settings.mode != Off:
    const
      ReadWrite = 3'i32
      SharedAnonymous = int32(MapAnonymous or 1)
    let p = cMmap(nil, uint(sizeof(Shared)), ReadWrite, SharedAnonymous, -1'i32, 0)
    if cast[int](p) == -1: quit "lengi: no memory for the orders"
    result.shared = cast[SharedPtr](p)
    if settings.mode == Replay:
      var choices: seq[Choice] = @[]
      discard parseOrder(settings.plan, choices)
      result.plan = initPlan(settings.notes)
      follow result.plan, choices
    result.shared[].allChoices = settings.bound >= 0 or settings.plan.endsWith(",all")

proc noLoop(): Loop =
  Loop(state: @[], left: 1, length: 1, reads: @[], written: @[], stale: false, progress: true, changed: false,
       idle: false, newest: false)

proc now(o: Orders): int32 {.inline.} = o.shared[].count

proc giveUp(o: var Orders; ending: RunEnd) =
  ## Nothing more can be learnt from this order. In a replay the program goes on.
  if not o.isChild: return
  o.shared[].ending = ending
  o.shared[].waiting = 0'u64
  for t in 0 ..< min(o.where.len, MostThreads):
    if o.where[t] == AtPoint:
      o.shared[].waiting = o.shared[].waiting or bit(int32(t))
      o.shared[].points[t] = o.points[t]
      o.shared[].cause[t] = o.cause[t]
  if ending != Finished: cExitNow 0'i32

proc endOrder*(o: var Orders; ending: Ending) =
  ## At the end of the program, also after an error. The process of an order ends here.
  if o.mode == Explore and not o.started: say "the program has only one order"
  if o.isChild:
    o.shared[].cut = ending.finding in {ErrorFound, UnsupportedFound} and not o.stuck
    giveUp o, Finished
    leaveCapture ending

proc tooLong*(o: var Orders) = giveUp o, TooLong

proc waitsOutside*(o: var Orders) = giveUp o, WaitsOutside

proc lastEvent(o: Orders): int =
  ## The one that is no pick, or -1.
  result = int(o.shared[].count) - 1
  while result >= 0 and o.shared[].events[result].isPick: dec result

proc runningEvent*(o: Orders): int32 {.inline.} = int32(lastEvent(o))

proc choicesSince*(o: Orders; thread: int): int32 =
  ## The first event after the running thread came to its operation. What a place before a store that ran later would
  ## give, another order of the threads gives with the newest value. Without the reduction all choices are tried.
  if o.shared[].allChoices: -1'i32 else: o.ready[thread]

proc addThread*(o: var Orders) =
  ## The next number. The running event has created it.
  if o.where.len == MostThreads:
    tooLong o
    quit "lengi: more than " & $MostThreads & " threads"
  o.where.add Running
  o.turns.add 0
  o.points.add point(nowhere())
  o.ready.add 0'i32
  o.cause.add int32(lastEvent(o))
  o.loops.add noLoop()
  o.results.add unset()

proc arrive*(o: var Orders; thread: int; p: Point) =
  ## The thread is before an operation, or in one where it waits.
  o.where[thread] = AtPoint
  o.points[thread] = p
  o.ready[thread] = now(o)

proc handedOver*(o: var Orders; address: uint64) =
  ## Another thread has released the lock of a thread that may be before its own release. See `lockPoint` in points.nim.
  for t in 0 ..< o.points.len:
    if o.points[t].role == Releases and o.points[t].first.lo == address: o.points[t].role = Touches

proc blocked*(o: var Orders; thread: int) = o.where[thread] = Suspended
  ## It waits for another thread, without a time limit.

proc woken*(o: var Orders; thread: int; p: Point) =
  ## By the running event.
  arrive o, thread, p
  o.cause[thread] = int32(lastEvent(o))

proc hole*(o: var Orders; h: Hole) =
  if o.mode == Off: return
  if h == UsesFiles and not o.started: o.usesFilesFirst = true
  o.shared[].holes.incl h

proc record(o: var Orders; e: Event) =
  let i = int(o.shared[].count)
  if i >= MostEvents:
    tooLong o
    quit "lengi: more than " & $MostEvents & " choices in one order"
  o.shared[].events[i] = e
  o.shared[].count += 1'i32

proc settle*(o: var Orders) =
  ## The last event is over: the threads that it concerns have to be tried again, and loops see new values.
  let i = lastEvent(o)
  if i < 0: return
  let p = happened(o.shared[].events[i])
  if o.sleeping != 0'u64:
    for t in 0 ..< o.points.len:
      if has(o.sleeping, int32(t)) and depend(o.points[t], p): o.sleeping = o.sleeping and not bit(int32(t))
  if o.shared[].events[i].same or not (p.first.writes or p.second.writes): return
  for t in 0 ..< o.loops.len:
    if o.loops[t].changed: continue
    for k in 0 ..< o.loops[t].reads.len:
      let r = o.loops[t].reads[k]
      if p.first.writes and overlap(p.first, r) or p.second.writes and overlap(p.second, r): o.loops[t].changed = true

proc isIdle*(o: Orders; thread: int): bool {.inline.} = o.loops[thread].idle and not o.loops[thread].changed

proc keep(l: var Loop; state: seq[Scalar]; length: int) =
  l.state = state
  l.length = length
  l.left = length
  l.reads = @[]
  l.written = @[]
  l.stale = false
  l.changed = false
  l.idle = false
  l.progress = false

proc choose*(o: var Orders; enabled: uint64): int =
  ## The thread that has the next turn. `enabled` is not empty.
  if not o.started:
    o.started = true
    if o.mode == Explore: explore o
  let i = int(o.shared[].count)
  var idle = 0'u64
  for t in 0 ..< o.loops.len:
    if isIdle(o, t): idle = idle or bit(int32(t))
  let normal = usual(o.last, enabled)
  var next = normal
  if o.isChild:
    if o.settings.bound < 0 and i == int(o.shared[].sleepAt): o.sleeping = o.shared[].sleeping
    if i < int(o.shared[].planned): next = o.shared[].plan[i]
    elif o.settings.bound < 0:
      let awake = enabled and not o.sleeping
      if awake == 0'u64: giveUp o, Redundant
      next = usual(o.last, awake)
      let others = awake and not bit(next)
      if o.row >= Patience and others != 0'u64: next = following(next, others)   # it may wait for them without an end
  else:
    let before = max(o.last, 0'i32)
    next = int32(choose(o.plan, before, o.turns[before], OnTurn, normal, normal))
  if next < 0'i32 or next >= int32(o.where.len) or not has(enabled, next): next = normal   # the parent notices it
  let t = int(next)
  record o, Event(point: o.points[t], isPick: false, failed: false, same: false, thread: next,
                  cause: o.cause[t], chosen: 0'i32, options: 0'i32, switches: o.switches, enabled: enabled, idle: idle,
                  sleeping: o.sleeping)
  o.cause[t] = -1'i32
  o.row = if next == o.last: o.row + 1 else: 0
  if o.last >= 0'i32 and next != o.last and has(enabled, o.last): o.switches += 1'i32
  o.last = next
  o.sleeping = o.sleeping and not bit(next)
  o.where[t] = Running
  inc o.turns[t]
  o.granted = true
  if o.loops[t].idle:
    let state = o.loops[t].state
    keep o.loops[t], state, 1
  result = t

proc pick*(o: var Orders; options: int): int =
  ## One of several results of the running operation, 0 is the usual one.
  if options <= 1 or not o.started: return 0
  let i = int(o.shared[].count)
  var chosen = 0'i32
  if o.isChild:
    if i < int(o.shared[].planned): chosen = o.shared[].plan[i]
  else: chosen = int32(choose(o.plan, o.last, o.turns[o.last], OnPick, 0, 0))
  if chosen < 0'i32 or int(chosen) >= options: chosen = 0'i32
  record o, Event(point: point(nowhere()), isPick: true, failed: false, same: false, thread: o.last,
                  cause: -1'i32, chosen: chosen, options: int32(options), switches: o.switches,
                  enabled: 0'u64, idle: 0'u64, sleeping: 0'u64)
  result = int(chosen)

proc notWritten*(o: var Orders) =
  ## The running operation could have written, but did not.
  let i = lastEvent(o)
  if i >= 0: o.shared[].events[i].failed = true

proc sameValue*(o: var Orders) =
  ## The running operation has not changed the value.
  let i = lastEvent(o)
  if i >= 0: o.shared[].events[i].same = true

# --- loops that wait

proc hasRead*(o: var Orders; thread: int; old: bool) =
  ## The running event has read, `old` if it did not give the newest value.
  o.loops[thread].reads.add o.points[thread].first
  if o.points[thread].second.writes: o.loops[thread].reads.add o.points[thread].second   # a futex
  o.loops[thread].stale = o.loops[thread].stale or old

proc hasWritten*(o: var Orders; thread: int; id: AllocId) =
  ## A plain store.
  const Most = 64
  if o.loops[thread].written.find(id) >= 0: return
  if o.loops[thread].written.len == Most: o.loops[thread].progress = true
  else: o.loops[thread].written.add id

proc wantsNewest*(o: Orders; thread: int): bool {.inline.} = o.loops[thread].newest

proc failsOnce*(o: var Orders; thread, place: int): bool =
  ## A weak compare-exchange may fail without a reason, here once at every place in the code.
  if o.loops[thread].newest or o.flaky.find(place) >= 0: return false
  result = pick(o, 2) == 1
  if result: o.flaky.add place

proc sameState(a, b: seq[Scalar]): bool =
  result = a.len == b.len
  if not result: return
  for i in 0 ..< a.len:
    if a[i].bits != b[i].bits or a[i].prov != b[i].prov or a[i].init != b[i].init: return false

proc comesToRead*(o: var Orders; thread: int; state: seq[Scalar]) =
  ## Before a load or a compare-exchange. An empty state is one that cannot be compared.
  if o.loops[thread].progress or state.len == 0:
    o.loops[thread].newest = false
    keep o.loops[thread], state, 1
  elif sameState(o.loops[thread].state, state):
    if o.loops[thread].stale:
      keep o.loops[thread], state, 1
      o.loops[thread].newest = true
    elif o.loops[thread].changed: keep o.loops[thread], state, 1
    else: o.loops[thread].idle = true
  else:
    dec o.loops[thread].left
    if o.loops[thread].left == 0:
      let length = 2 * o.loops[thread].length
      keep o.loops[thread], state, length
