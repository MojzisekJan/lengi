## Runs the instructions that `lower.nim` makes.
##
## Threads take turns. `Vm.frames` and `Vm.regs` belong to the running one, the others wait in `Vm.stacks`. Another
## one gets its turn when a thread waits, after unlock, signal and create, before some atomic operations, and after a
## number of steps. `stopAt` is the step of the next switch or of `--max-steps`, so the loop has only one number to
## compare with.

import std / [tables, sets, syncio, strutils, algorithm]
import "../compiler/src/lib" / intrinsics
import values, memory, modules, code, symbols, expressions, lower, arithmetic, partial, builtins
import cnames, arglists, transfer, externs, stdio, sockets, descriptors, threads, races, lockorder, processes, signals
import leaks, marks, messages, report, capture, orders, points, closures
import peephole, backwards, inputs, trace, hooks, costs, hookcheck, exclusive, varparams, noalloc, refcosts, faults, coverage, calls, budget, growth
import switches, turns, lostupdates
import laws, lawcheck, keeplaws, snapshots, contracts
from stores import Kept, AtomicUse, Loading, Storing, Updating, Swapping
from emitter import startOfBody, isLibFile
from cfiles import cBody, definedAt, callsAround
from parts import start, wantsFree

type
  Coverage* = enum
    ## Whether a run notes the lines that ran, and which lines there are.
    NoLines, RanLines, AllLines

  Track* = object
    ## What `--track` names.
    heapBlock*: int      ## its number, or 0
    name*: string        ## of a variable, or ""
    offset*: int = -1    ## -1 for the history of the block

  Options* = object
    leaks*: bool
    track*: Track
    costs*: bool         ## print what the heap blocks of each source line cost
    growth*: bool        ## compare the steps of each proc with its input
    budget*: bool        ## leave a note with the costs for `lengi test`
    hooks*: bool         ## test the hooks of the program with the values that it destroys
    coverage*: Coverage
    laws*: bool          ## test `==`, `hash`, `<` and the like with the values that the program compares
    contracts*: bool     ## test `requires`, `ensures` and `assume`
    weak*: bool          ## try wrong results
    trial*: WrongResult        ## the wrong result of this run
    exclusive*: bool     ## find changes of `var` parameters from outside
    arrayBounds*: bool   ## find accesses that leave an array but not its object
    maxSteps*: int64     ## 0: no limit. Counted are calls and jumps backwards.
    seed*: int           ## for the order in which threads run
    maxHeap*: int        ## in megabytes, 0: no limit. Above it `malloc` returns nil.
    style*: Style        ## of the reports
    restart*: Restart    ## the options without --seed
    orders*: OrderSettings
    faults*: Faults      ## calls that fail on purpose
    batch*: nil Batch        ## runs the program with many inputs
    notes*: NotesPtr         ## where the choices of this run go, for --shortest
    switches*: string        ## the choices for this run, see switches.nim, or ""
    tellsTurns*: bool        ## print the switches of threads at the end
    lostUpdates*: bool       ## find writes that ignore another one, see lostupdates.nim

  Frame = object
    p: ProcPtr
    base: int            ## of its registers
    pc: int              ## the next instruction, while another proc runs
    dest: int32          ## the register of the caller that gets the result, or -1
    mark: int32          ## a number of its own if it has called `setjmp`, otherwise 0

  Frames = object
    ## A stack of frames. A copy shares the memory, `freeStacks` gives it back.
    data: unchecked ptr UncheckedArray[Frame]
    len, cap: int

  Stack = object
    ## Of a thread that does not run.
    frames: Frames
    regs: Regs

  Outcome = enum
    Done, Failed, Exited,
    Stopped,     ## by a signal that the program does not handle
    Back         ## the thread `parked` has its turn, or the program is over

  Writes = object
    ## To one tracked variable, or to the tracked block.
    site: Site
    count: int
    last: seq[string]    ## as printed

  ManualCalls = object
    ## Of `GC_ref` or `GC_unref` for the block of `--track`.
    count: int
    places: seq[string]
    counts: seq[int]     ## by place

  Abandoned = object
    ## A thread ended with a lock of the standard library, and any other thread may still release it.
    thread: int
    held: HeldLock
    report: Report
    key: uint64          ## see `foundKey`

  AbortCall = object
    ## `depth` counts the frames of the thread with the one that called `abort`.
    thread, depth: int

  Vm = object
    m: Machine
    host: Host
    opts: Options
    regs: Regs
    frames: Frames
    steps: int64
    stopAt: int64        ## the step where something has to be done: the limit is reached or another thread runs
    failure: Failure
    unset: Site          ## where the bytes without a value began that it is about
    threads: Threads
    stacks: seq[Stack]   ## by thread, empty for an ended one and for the running one, that is in `frames` and `regs`
    spareStacks: seq[Stack]
    stopped: seq[Proc]     ## initialisers that failed, the report still needs their positions
    regCount: int        ## of the running thread
    family: Family
    signals: Signals
    forkedAt: SrcPos     ## the call that made this process, without a file for the first one
    lastMark: int32      ## the newest one in a frame
    divided: bool        ## see `divide`
    aborts: seq[AbortCall]   ## those whose handler runs, the newest one last
    fixed: int           ## above 0 no other thread may run
    pauseNow: bool     ## before the next atomic operation
    atomicNow: bool
    watch: bool          ## there are several threads, so accesses are recorded to find data races
    ordered: bool        ## the option --all-orders: threads take turns only at the points of points.nim
    quiet: int           ## the depth of the frame of a lock of the library, whose steps are no points, or 0
    quietProc: nil ProcPtr
    parked: int          ## a thread that has no frames because it is at the end of the program, or -1
    updates: LostUpdates
    lost: Lost           ## for the report `lost-update`
    turns: Turns         ## for `tellsTurns`
    lastTurn: int        ## the thread that had the last one
    stackWords: seq[seq[Pointer]]   ## of each thread, for `lengi_stack_word`
    raced: Failure       ## found while variables were released
    writes: seq[Writes]
    refCosts: RefCosts   ## for `--costs`
    calls: Calls         ## for `--budget`
    growth: Growth
    refCalls, unrefCalls: ManualCalls    ## for the history of a block
    unclearCalls: bool   ## a change of the count may have come from one of the two, or not
    releasedLast: bool   ## the count has just gone below one reference
    other: Access        ## the access that a data race conflicts with
    abandoned: seq[Abandoned]
    stoppedBy: int32             ## the signal
    failedCheck: Report          ## why the program ended itself, without a note if it was no failed check
    heldAtEnd: HeldLock          ## for the report `held-lock`
    test: HookTest               ## for `--hooks`
    endedVars: Table[int, int]   ## with `--leaks`: the thread variables of ended threads, by the blocks they had

proc tracks*(t: Track): bool = t.heapBlock > 0 or t.name.len > 0

const
  RegCount = 16 * 1024 * 1024
  ThreadRegCount = 2 * 1024 * 1024   ## more than a stack of 8 MB needs. Only what is used takes memory
  HandlerDest = -2'i32       ## in `Frame.dest`: the frame belongs to the handler of a signal
  WeakFailure = 8        ## one weak compare-exchange in this many fails without a reason
  Behind = 4             ## one atomic operation that can write in this many may come before the newest store
  AtomicSwitch = 4       ## one atomic operation in this many lets another thread run first
  LockPause = 4          ## a thread stands still for a while before one lock in this many
  Quantum = 200          ## a thread runs for 1 to this many steps
  MaxFrames = 1_200_000

proc cMalloc(size: int): Regs {.importc: "malloc", header: "<stdlib.h>".}

proc cRealloc(p: pointer; size: int): pointer {.importc: "realloc", header: "<stdlib.h>".}
proc cFree(p: pointer) {.importc: "free", header: "<stdlib.h>".}

proc noFrames(): Frames = Frames(data: nil, len: 0, cap: 0)

proc `[]`(s: Frames; i: int): var Frame {.inline.} = s.data[i]

proc grow(s: var Frames) {.noinline.} =
  s.cap = max(64, 2 * s.cap)
  s.data = cast[unchecked ptr UncheckedArray[Frame]](cRealloc(cast[pointer](s.data), s.cap * sizeof(Frame)))
  if s.data == nil: outOfMemory()

proc add(s: var Frames; f: Frame) {.inline.} =
  if s.len == s.cap: grow s
  s.data[s.len] = f
  inc s.len

proc goOnAt(vm: var Vm; pc: int) {.inline.} =
  ## The frame on top continues there after another one was on top of it.
  vm.frames[vm.frames.len-1].pc = pc

proc callPc(f: Frame): int {.inline.} =
  ## Where a frame that is not on top is. It may not have begun yet when a signal comes.
  max(f.pc - 1, 0)

proc frameLine(vm: Vm; frame, pc: int): int {.inline.} =
  ## The instruction that the frame is at. The one on top is at `pc`.
  if frame == vm.frames.len - 1: pc else: callPc(vm.frames[frame])

proc freeRegister(vm: Vm): int =
  ## The first one behind those of the frame on top.
  result = 16
  if vm.frames.len > 0:
    let top = vm.frames[vm.frames.len-1]
    result = top.base + int(top.p.nregs)

proc free(s: Stack) =
  cFree cast[pointer](s.frames.data)
  cFree cast[pointer](s.regs)

proc offset(r: Regs; n: int): Regs {.inline.} =
  cast[Regs](cast[uint](r) + uint(n * sizeof(Scalar)))

const ModuleInit = "`ini"   ## the proc with the top-level code of a module

proc isLibrary(pos: SrcPos): bool = libraryPart(pos.file) >= 0

proc fillPosition(m: Machine; p: ProcPtr; i: int) {.noinline.} =
  let node = p.positions[i].node
  let user = p.positions[i].user
  p.positions[i].pos = posOf(m.prog, node)
  p.positions[i].userPos = posOf(m.prog, user)
  p.spots[i].site = newSite(m.mem, "", p.positions[i].userPos)
  p.spots[i].userInLib = isLibrary(p.positions[i].userPos)
  p.spots[i].known = true

proc positionIndex(m: Machine; p: ProcPtr; pc: int): int =
  result = int(p.lines[pc])
  if not p.spots[result].known: fillPosition(m, p, result)

proc userSite(m: Machine; p: ProcPtr; pc: int): Site =
  let i = positionIndex(m, p, pc)
  result = p.spots[i].site

proc initSite(vm: Vm; pc: int): Site {.noinline.} =
  ## The innermost position in the code that a module runs at the start.
  var i = vm.frames.len - 1
  while vm.frames[i].p.name != ModuleInit: dec i
  result = userSite(vm.m, vm.frames[i].p, frameLine(vm, i, pc))

proc findSite(vm: Vm; pc: int; frame: var int): Site =
  ## Where a heap block is allocated or freed: the innermost position that is not in the standard library. For the start
  ## of a library module that would be an `import` of the program, so it is a position in the library then. `frame` is
  ## the one of that position, or -1 if its callers say nothing.
  var i = vm.frames.len - 1
  var p = vm.frames[i].p
  var at = positionIndex(vm.m, p, pc)
  frame = -1
  while p.spots[at].userInLib:
    dec i
    if i < 0: return userSite(vm.m, vm.frames[vm.frames.len-1].p, pc)
    p = vm.frames[i].p
    at = positionIndex(vm.m, p, callPc(vm.frames[i]))
    if not p.spots[at].userInLib and vm.frames[i+1].p.name == ModuleInit: return initSite(vm, pc)
  frame = i
  result = p.spots[at].site

proc blockSite(vm: Vm; pc: int): Site =
  var frame = 0
  findSite(vm, pc, frame)

proc inlinedSite(m: Machine; p: ProcPtr; call: int): Site =
  if not p.inlinedCalls[call].known:
    let pos = posOf(m.prog, p.inlinedCalls[call].call)
    p.inlinedCalls[call].known = true
    if pos.file.len > 0 and not isLibrary(pos): p.inlinedCalls[call].site = newSite(m.mem, "", pos)
  result = p.inlinedCalls[call].site

iterator inlinedAt(p: ProcPtr; at: int): int =
  ## The calls whose code is around this position, the innermost first.
  var k = p.spots[at].inlined
  while k >= 0'i32:
    yield int(k)
    k = p.inlinedCalls[int(k)].outer

proc isRepeated(vm: Vm; i: int): bool {.inline.} =
  ## The same call as in one of the two frames above it, as in a recursion of one proc or of two destructors.
  result = false
  for k in i + 1 .. min(i + 2, vm.frames.len - 2):
    if vm.frames[i].pc == vm.frames[k].pc and vm.frames[i].p == vm.frames[k].p: return true

proc allocatesRef(vm: Vm): bool {.noinline.} =
  ## The compiler calls `allocFixed` for the object of a `ref`, and for nothing else.
  ## With the default allocator lengi replaces `allocFixed` itself, so it has no frame. `heapCall` handles that.
  let p = vm.frames[vm.frames.len-1].p
  result = p.name == "allocFixed" and isLibrary(posOf(vm.m.prog, p.decl))

proc isNimStart(m: Machine; p: ProcPtr): bool =
  ## What Nim 2 calls before the code of the main module.
  m.prog.hasNim and p.name in ["NimMainInner", "NimMain", "main"]

const
  NoLine = -1'i32          ## in `Spot.line`: all of it is in the library
  SeveralLines = -2'i32

proc lineAt(m: Machine; p: ProcPtr; at: int): int32 =
  ## The number of the line of this position and of the calls that were inlined around it.
  result = if p.spots[at].userInLib: NoLine else: lineOf(m.mem, p.spots[at].site)
  for k in inlinedAt(p, at):
    let site = inlinedSite(m, p, k)
    if site == NoSite: continue
    let line = lineOf(m.mem, site)
    if result == NoLine: result = line
    elif result != line: return SeveralLines

proc heapSite(vm: Vm; pc: int): Site =
  ## The same with two callers. The library and the start of the program do not count, nor does
  ## a caller on the line that was named just before it.
  const Depth = 12     ## enough to come out of the library, and a deep recursion must not cost much
  if vm.m.mem.marksRefs: vm.m.mem.nextIsRef = allocatesRef(vm)
  var i = 0
  result = findSite(vm, pc, i)
  if i < 0: return
  var callers: Callers = [NoSite, NoSite]
  var n = 0
  var last = lineOf(vm.m.mem, result)
  template take(site: Site) {.untyped.} =
    let s = site
    if s != NoSite and n < callers.len:
      let line = lineOf(vm.m.mem, s)
      if line != last:
        callers[n] = s
        last = line
        inc n
  let first = max(0, i - Depth)
  while i >= first and n < callers.len:
    let p = vm.frames[i].p
    let line = p.spots[int(p.lines[frameLine(vm, i, pc)])].line
    if (line == last or line == NoLine) and vm.frames[i].dest != HandlerDest:
      dec i            # as most frames of a recursion, it has no other line to take
      continue
    if isRepeated(vm, i):
      dec i
      continue
    let at = positionIndex(vm.m, p, frameLine(vm, i, pc))
    if i == 0 and p.name == "`main" or isNimStart(vm.m, p): break
    if line == 0'i32: p.spots[at].line = lineAt(vm.m, p, at)
    if not p.spots[at].userInLib: take p.spots[at].site
    for k in inlinedAt(p, at): take inlinedSite(vm.m, p, k)
    if vm.frames[i].dest == HandlerDest: break   # nothing called it
    dec i
  result = withCallers(vm.m.mem, result, callers)

proc firstUnset(r: Regs; first, count: int): Scalar =
  result = number(0)
  for i in first ..< first + count:
    if result.init and not r[i].init: result = r[i]

proc unsetOperand(vm: Vm; i: Instr): Scalar =
  ## A register without a value that the instruction uses.
  let r = offset(vm.regs, vm.frames[vm.frames.len-1].base)
  result = number(0)
  case i.op
  of OpStoreI, OpStoreBits, OpStore, OpZero: result = r[int(i.a)]
  of OpCopy:
    result = firstUnset(r, int(i.a), 1)
    if result.init: result = r[int(i.b)]
  of OpCall, OpCallReady, OpCallPtr: discard      # another argument may be without a value too
  of OpExtern, OpIntrinsic: result = firstUnset(r, int(i.b), int(i.imm))
  of OpAdd, OpSub, OpMul, OpAnd, OpOr, OpXor, OpShl, OpShrS, OpShrU, OpDivS, OpDivU, OpModS, OpModU, OpSetEq, OpSetNe,
     OpSetLtS, OpSetLeS, OpSetLtU, OpSetLeU, OpFloat, OpFuse, OpJEq, OpJNe, OpJLtS, OpJLeS, OpJLtU, OpJLeU, OpIndex,
     OpOvf, OpRetAgg:
    result = r[int(i.b)]
    if result.init: result = r[int(i.c)]
    if result.init and i.op == OpFuse: result = r[int(i.imm)]
  else: result = r[int(i.b)]

proc stop(vm: var Vm; pc: int; f: Failure): Outcome {.noinline.} =
  vm.failure = f
  if f.kind == UninitUse:
    vm.unset = Site(f.detail)
    if vm.unset == NoSite: vm.unset = originOf(unsetOperand(vm, vm.frames[vm.frames.len-1].p.code[pc]))
  goOnAt vm, pc + 1
  result = Failed

proc uninit(vm: var Vm; pc: int; what: string): Outcome {.noinline.} =
  stop(vm, pc, failure(UninitUse, what & " uses an uninitialised value"))

proc uninitAddress(vm: var Vm; pc: int): Outcome {.noinline.} =
  stop(vm, pc, failure(UninitUse, "an uninitialised value is used as an address"))

proc showEvent(vm: var Vm; pc: int) {.noinline.}
proc countRefs(vm: var Vm; op: CountOp; address: Scalar; pc: int) {.noinline.}

template noteEvent(at: int) {.untyped.} =
  if vm.m.mem.event.kind != NoEvent: showEvent vm, at

proc loadFailure(vm: var Vm; pc: int; p: Pointer; size, align: int; dest: var Scalar): bool {.noinline.} =
  ## The slow way of a load. True when it failed.
  let f = loadNoted(vm.m.mem, p, size, align, dest)
  result = f.failed
  if result: discard stop(vm, pc, f)
  else: noteEvent pc

proc storeFailure(vm: var Vm; pc: int; p: Pointer; size, align: int; v: Scalar): bool {.noinline.} =
  let f = storeScalar(vm.m.mem, p, size, align, v)
  result = f.failed
  if result: discard stop(vm, pc, f)
  noteEvent pc

proc exec(vm: var Vm): Outcome

proc setWatch(vm: var Vm) {.inline.} =
  ## With `--growth` the accesses of one thread are followed too.
  vm.watch = (vm.threads.races.active or vm.growth.on) and vm.fixed == 0

proc accessName(vm: Vm): string =
  ## Of `other`: "atomic write by thread 1"
  if vm.other.allocates: return "allocation by " & threadName(int(vm.other.thread))
  result = if vm.other.atomic: "atomic " else: ""
  result.add (if vm.other.write: "write" else: "read") & " by " & threadName(int(vm.other.thread))

proc noteUpdate(vm: var Vm; pc: int; p: Pointer; size: int; write: bool): Failure {.noinline.} =
  ## For `--lost-updates`.
  result = ok()
  let me = vm.threads.current
  let top = vm.frames[vm.frames.len-1]
  if not write:
    hasRead vm.updates, me, p, size, locksOf(vm.threads.races.order, me), cast[int](addr top.p.code[pc]), blockSite(vm, pc)
    return
  dropFreed vm.updates, vm.m.mem
  if not hasWritten(vm.updates, me, p, size, locksOf(vm.threads.races.order, me), blockSite(vm, pc), vm.lost): return
  const Depth = 30
  var callers: seq[Caller] = @[]
  for i in max(vm.frames.len - Depth, 0) ..< vm.frames.len - 1:
    callers.add Caller(p: vm.frames[i].p, pc: callPc(vm.frames[i]), base: vm.frames[i+1].base - vm.frames[i].base)
  if isFromReading(vm.m, vm.lost, top.p, pc, callers) and
      not isChosenAnew(vm.m, vm.updates, me, vm.lost, top.p, pc, callers):
    result = failure(LostUpdate, $size & "-byte write of " & title(vm.m.mem, p.prov) & " loses the write by " &
      threadName(vm.lost.thread) & ", the value comes from an older one", p.prov)

proc noteAccess(vm: var Vm; pc: int; address: Pointer; size: int; write, atomic: bool): Failure {.noinline.} =
  let p = settled(vm.m.mem, address)
  result = ok()
  if vm.growth.on:
    var base, whole = 0'u64
    bounds vm.m.mem, p.prov, base, whole
    access vm.growth, vm.threads.current, p, base, size, int(whole), write
    if not vm.threads.races.active: return
  if vm.opts.lostUpdates and not atomic:
    result = noteUpdate(vm, pc, p, size, write)
    if result.failed: return
  if vm.ordered and write and not atomic: hasWritten vm.threads.orders, vm.threads.current, p.prov
  let races = access(vm.threads.races, vm.m.mem, vm.threads.current, p, size, write, atomic, vm.other)
  if vm.threads.races.unnamed.len > 0: name vm.threads.races, blockSite(vm, pc)
  if races:
    let what = (if atomic: "atomic " else: "") & (if write: "write" else: "read")
    result = failure(DataRace, what & " of " & plural(size, "byte") & " of " & title(vm.m.mem, p.prov) &
      " races with the " & accessName(vm), p.prov)

proc noteRelease(vm: var Vm; address: Pointer): Failure {.noinline.} =
  result = ok()
  if isLent(vm.m.mem, address.prov): return
  let p = settled(vm.m.mem, address)
  if vm.growth.on: released vm.growth, p
  if vm.threads.races.active and released(vm.threads.races, vm.threads.current, p, vm.other):
    result = failure(DataRace, "the release of " & title(vm.m.mem, p.prov) & " races with the " & accessName(vm),
                     p.prov)

proc isQuiet(vm: Vm): bool =
  ## The running steps belong to one operation of a lock.
  vm.quiet > 0 and vm.frames.len >= vm.quiet and vm.frames[vm.quiet-1].p == vm.quietProc

proc choosePlace(vm: var Vm; choices: int; isLoad: bool): int =
  ## Of an atomic operation in the history of its variable, as steps back from the newest store.
  if vm.ordered:
    let me = vm.threads.current
    if choices == Kept: hole vm.threads.orders, OldStores
    if isCut(vm.threads.races): hole vm.threads.orders, OldStrict
    result = place(vm.threads.races, if wantsNewest(vm.threads.orders, me): 0 else: pick(vm.threads.orders, choices))
    if isLoad: hasRead vm.threads.orders, me, result > 0
  else:
    result = if choices == 1 or not isLoad and below(vm.threads, Behind) > 0: 0
             else: place(vm.threads.races, below(vm.threads, choices))
    if vm.threads.plan.way == BySeed: return
    result = decide(vm.threads, vm.steps, OnValue, result)
    if not hasPlace(vm.threads.races, result, choices): result = 0

proc noteChange(vm: var Vm; op: IntrinsicOp; p: Pointer; width: int; old, dest: Scalar; isOdd: bool) =
  ## After an atomic operation that can write, for --all-orders. `isOdd`: it can end in another way next time.
  if isQuiet(vm): return
  let me = vm.threads.current
  if op == AtomicCompareExchangeOp and dest.bits == 0'u64: notWritten vm.threads.orders
  var now = unset()
  discard loadScalar(vm.m.mem, p, width, width, now)
  if now.bits == old.bits and now.prov == old.prov and now.init == old.init:
    sameValue vm.threads.orders
    hasRead vm.threads.orders, me, isOdd
  else: vm.threads.orders.loops[me].progress = true

proc noteAtomic(vm: var Vm; pc: int; op: IntrinsicOp; a: Regs; width, back: int; dest, value: Scalar): Failure =
  ## `dest` is the result of the operation and `value` what the variable has where the operation has its place, `back`
  ## steps behind the newest store. The memory order is an argument of the GCC function.
  let me = vm.threads.current
  let p = settled(vm.m.mem, toPointer(a[0]))
  let event = if vm.ordered: runningEvent(vm.threads.orders) else: 0'i32
  template order(i: int): int {.untyped.} = int(a[i].bits and 0xff'u64)
  template load(order: int) {.untyped.} = atomicLoad vm.threads.races, me, p, width, order, back, event
  template store(order: int; update: bool) {.untyped.} =
    atomicWrite vm.threads.races, me, p, width, order, back, value, update, event
  let stored = op != AtomicLoadOp and (op != AtomicCompareExchangeOp or dest.bits != 0'u64)
  result = noteAccess(vm, pc, p, width, stored, true)
  case op
  of AtomicLoadOp: load order(1)
  of AtomicStoreOp: store order(2), false
  of AtomicClearOp: store order(1), false
  of AtomicTestAndSetOp: store order(1), true
  of AtomicCompareExchangeOp:
    if not result.failed: result = noteAccess(vm, pc, toPointer(a[1]), width, not stored, false)
    if stored: store order(4), true
    else: load order(5)
  else: store order(2), true

proc instrPlace(vm: Vm; pc: int): int =
  ## A number for the running instruction.
  cast[int](addr vm.frames[vm.frames.len-1].p.code[pc])

proc isAtomic(op: IntrinsicOp): bool {.inline.} = op >= AtomicLoadOp and op <= AtomicThreadFenceOp

proc orderArgument(op: IntrinsicOp): int =
  case op
  of AtomicThreadFenceOp: 0
  of AtomicLoadOp, AtomicClearOp, AtomicTestAndSetOp: 1
  of AtomicCompareExchangeOp: 4
  else: 2

proc choicesOf(vm: var Vm; op: IntrinsicOp; a: Regs; p: Pointer; width: int): int =
  ## How many places the operation can have in the history of its variable.
  let me = vm.threads.current
  var event = vm.threads.rests
  var since = -1'i32
  if vm.ordered:
    if isQuiet(vm): return 1
    event = runningEvent(vm.threads.orders)
    since = choicesSince(vm.threads.orders, me)
  if knowsNewest(vm.threads.races, me, p, width): return 1
  let use = case op
            of AtomicLoadOp: Loading
            of AtomicStoreOp, AtomicClearOp: Storing
            of AtomicCompareExchangeOp: Swapping
            else: Updating
  var expected = unset()
  var failOrder = 0
  if use == Swapping:
    if loadScalar(vm.m.mem, toPointer(a[1]), width, width, expected).failed or not expected.init: return 1
    failOrder = int(a[5].bits and 0xff'u64)
  let settled = if vm.ordered: 0'i32 else: event
  let who = user(me, int(a[orderArgument(op)].bits and 0xff'u64), event, since, settled, failOrder, expected,
                 weak = use == Swapping and a[3].bits != 0'u64)
  result = places(vm.threads.races, p, width, who, use)

proc atomicCall(vm: var Vm; pc: int; op: IntrinsicOp; a: Regs; n, size: int; dest: var Scalar): Failure {.noinline.} =
  ## An atomic operation while there are several threads.
  if op == AtomicThreadFenceOp:
    fence vm.threads.races, vm.threads.current, int(a[0].bits and 0xff'u64),
      (if vm.ordered: runningEvent(vm.threads.orders) else: 0'i32)
    return ok()
  let width = if op in {AtomicClearOp, AtomicTestAndSetOp}: 1 else: size
  if not vm.threads.races.active:
    result = callIntrinsic(vm.m, op, a, n, width, dest)
    if not result.failed: result = noteAccess(vm, pc, toPointer(a[0]), width, op != AtomicLoadOp, true)
    return
  let p = settled(vm.m.mem, toPointer(a[0]))
  var newest = unset()
  let valid = a[0].init and not loadNoted(vm.m.mem, p, width, width, newest).failed
  if not valid: return callIntrinsic(vm.m, op, a, n, width, dest)
  comesTo vm.threads.races, p, width
  if op != AtomicLoadOp: keepHistory vm.threads.races, p, width, newest
  let back = choosePlace(vm, (if newest.init: choicesOf(vm, op, a, p, width) else: 1), op == AtomicLoadOp)
  let isLoad = op == AtomicLoadOp
  if back > 0:
    let count = if back == 1: "1 store" else: $back & " stores"
    tellChoice vm, pc, (if isLoad: "the load gives an older value, " & count & " back,"
                        else: "the operation comes " & count & " before the newest one,")
  # In its place an operation finds another value than the one in memory.
  if back > 0 and not isLoad: result = storeScalar(vm.m.mem, p, width, width, valueAt(vm.threads.races, p, width, back))
  result = callIntrinsic(vm.m, op, a, n, width, dest)
  if result.failed: return
  if isLoad:
    if back > 0: dest = valueAt(vm.threads.races, p, width, back)
    return noteAtomic(vm, pc, op, a, width, back, dest, dest)
  let flaky = op == AtomicCompareExchangeOp and a[3].bits != 0'u64 and dest.bits != 0'u64 and
    mayFail(vm.threads.races, back) and
    (if isTaken(vm.threads.races, p, width, back): true
     elif vm.ordered: failsOnce(vm.threads.orders, vm.threads.current, instrPlace(vm, pc))
     else: decide(vm.threads, vm.steps, OnFail, ord(below(vm.threads, WeakFailure) == 0)) == 1)
  if flaky:
    tellChoice vm, pc, "the weak compare-exchange fails without a reason"
    result = storeScalar(vm.m.mem, p, width, width, (if back > 0: valueAt(vm.threads.races, p, width, back) else: newest))
    dest = number(0)
  var value = unset()
  if not result.failed: result = loadScalar(vm.m.mem, p, width, width, value)
  if back > 0 and not result.failed:
    let event = vm.m.mem.event
    result = storeScalar(vm.m.mem, p, width, width, newest)
    vm.m.mem.event = event
  if not result.failed: result = noteAtomic(vm, pc, op, a, width, back, dest, value)
  if vm.ordered: noteChange vm, op, p, width, newest, dest, flaky or back > 0

proc noteTouches(vm: var Vm; pc: int): Failure {.noinline.} =
  ## The accesses of a C function that has just returned.
  result = ok()
  for i in 0 ..< vm.m.touches.len:
    let t = vm.m.touches[i]
    if not isOwn(vm.host, t.place):
      result = noteAccess(vm, pc, t.place, t.size, t.write, false)
      if result.failed: return

proc noteTransfer(vm: var Vm; pc: int; f: CFn; a: Regs; got: int): Failure {.noinline.} =
  ## The same for what `f` sends, or for the `got` bytes that it has received.
  var parts: seq[IoPart] = @[]
  var fits = true
  let sends = f in Senders
  var left = if sends: high(int) else: got
  result = ok()
  case f
  of FnWrite, FnSend, FnSendTo: parts.add IoPart(place: toPointer(a[1]), size: cast[int](a[2].bits))
  of FnRead, FnRecv, FnRecvFrom: parts.add IoPart(place: toPointer(a[1]), size: got)
  of FnReadv, FnWritev:
    if a[2].bits <= MaxParts: fits = not loadParts(vm.m, toPointer(a[1]), int(a[2].bits), parts).failed
    if fits: result = noteAccess(vm, pc, toPointer(a[1]), 16 * parts.len, false, false)
  of FnSendMsg:
    if loadMessageParts(vm.m, toPointer(a[1]), parts, fits).failed: fits = false
  else: discard
  if not fits: return     # the call itself reports what is wrong
  for part in parts:
    if not result.failed: result = noteAccess(vm, pc, part.place, min(part.size, left), not sends, false)
    left = max(left - part.size, 0)

proc notePoll(vm: var Vm; pc: int; a: Regs; done: bool): Failure =
  ## The list of `poll`: the descriptors and events are read, the results are written when it is `done`.
  result = ok()
  let list = toPointer(a[0])
  if a[1].bits > 1024'u64 or checkRead(vm.m.mem, list, 8 * int(a[1].bits), 4).failed: return
  for i in 0 ..< int(a[1].bits):
    if not result.failed:
      result = if done: noteAccess(vm, pc, list + 8 * i + 6, 2, true, false)
               else: noteAccess(vm, pc, list + 8 * i, 6, false, false)

proc waitingForLocks(vm: Vm): seq[int] =
  ## The threads that are in `acquire` of a lock of the standard library.
  result = @[]
  for i in 0 ..< vm.stacks.len:
    if i == vm.threads.current: continue
    for k in 0 ..< vm.stacks[i].frames.len:
      let p = vm.stacks[i].frames[k].p
      var event = LockGone
      if lockEvent(vm.m, p.name, p.decl, event) and event == LockWanted:
        result.add i
        break

proc lockCall(vm: var Vm; pc: int; event: LockEvent; address, value: Scalar): Failure {.noinline.} =
  ## The program is in a proc of a lock of the standard library. `value` is the result of `tryAcquire`.
  let me = vm.threads.current
  let p = settled(vm.m.mem, toPointer(address))
  let site = blockSite(vm, pc)
  result = ok()
  case event
  of LockWanted:
    vm.pauseNow = not vm.ordered and vm.threads.alive > 1 and vm.threads.plan.way != Followed and
      below(vm.threads, LockPause) == 0
    result = wantLock(vm.threads, p, site)
    take vm.threads.races.order, me, p, site
  of LockTried:
    if value.bits != 0'u64: take vm.threads.races.order, me, p, site
  of LockGiven:
    if not give(vm.threads.races.order, me, p.address):
      let isHeld = giveOther(vm.threads.races.order, p.address, waitingForLocks(vm))
      var state = unset()     # a lock that was moved in memory while it was held is known by its old address
      if not isHeld and not peekPart(vm.m, p, 4, state).failed and state.init and state.bits == 0'u64:
        return failure(BadCall, "release of a lock that no thread holds", p.prov)
      if vm.ordered: handedOver vm.threads.orders, p.address
  of LockGone: destroyed vm.threads.races.order, p.address

proc noteHeap(vm: var Vm; f: CFn; a: Regs): Failure =
  ## Before the call, the block is gone after it.
  if f in {FnFree, FnRealloc, FnMiFree, FnMiRealloc} and a[0].init: noteRelease(vm, toPointer(a[0]))
  else: ok()

proc initialise(vm: var Vm; p: Proc; free: int): Outcome =
  ## `p` sets the initial value of one global.
  vm.frames.add Frame(p: addr p[], base: free, pc: 0, dest: -1'i32)
  inc vm.fixed
  vm.watch = false
  result = exec(vm)
  dec vm.fixed
  setWatch vm
  if result != Done: vm.stopped.add p
  elif p.address.prov != NoAlloc: freeze(vm.m.mem, p.address)

proc runPending(vm: var Vm; free: int): Outcome =
  ## Sets the initial values of globals that were seen for the first time, as C does: constants first, then the others
  ## in the order in which they were added. A value may be computed from another one, also by a proc that it calls.
  ## `free` is the first unused register.
  result = Done
  let list = move(vm.m.pending)
  for constants in [true, false]:
    for p in list:
      if (p.address.prov != NoAlloc) == constants:
        result = initialise(vm, p, free)
        if result != Done: return

proc noteNewBlock(vm: var Vm; pc: int; address: Scalar) {.noinline.} =
  if vm.growth.on: allocated vm.growth, vm.threads.current, toPointer(address)
  if address.bits != 0'u64: allocated vm.threads.races, vm.threads.current, toPointer(address), blockSite(vm, pc)

proc arm(vm: var Vm; pc: int) {.noinline.} =
  ## The next allocation is one that may fail on purpose. Its place is the call stack.
  var key = 0xcbf29ce484222325'u64
  var i = vm.frames.len - 1
  mix key, uint64(pc)
  let first = max(0, i - Depth)
  while i >= first:
    mix key, cast[uint64](vm.frames[i].p)
    if i < vm.frames.len - 1: mix key, uint64(vm.frames[i].pc)
    dec i
  vm.m.faults.key = key
  vm.m.faults.armed = true

proc mayAllocate(vm: Vm; what: string): Failure {.noinline.} =
  ## No running proc of this thread has the pragma `noAlloc`.
  for i in countdown(vm.frames.len - 1, 0):
    if vm.frames[i].p.noAlloc:
      return failure(Allocates, vm.frames[i].p.name & " has the pragma noAlloc, but " & what)
  result = ok()

proc noteResize(vm: var Vm; pc: int; address, size: Scalar) =
  ## For `--growth`: `realloc` reads the old block. The new one counts as written by the same call.
  var old = 0
  let p = toPointer(address)
  if p.address != 0'u64 and not blockSize(vm.m.mem, p, old).failed:
    discard noteAccess(vm, pc, p, min(old, cast[int](size.bits)), false, false)

proc heapCall(vm: var Vm; p: ProcPtr; args: Regs; pc: int; dest: var Scalar): Failure =
  let n = p.sig.params.len
  for i in 0 ..< n:
    if not args[i].init: return unsetValue("argument " & $(i + 1) & " of " & p.name, args[i])
  case HeapOp(p.fn)
  of HeapNothing: return ok()
  of HeapInUse, HeapZero, HeapDone:
    dest = number(case HeapOp(p.fn)
                  of HeapInUse: heapInUse(vm.m.mem)
                  of HeapDone: 1
                  else: 0)
    return ok()
  else: discard
  let last = args[n-1]
  if HeapOp(p.fn) == HeapFreeFrame:
    var callee = number(0)
    result = loadScalar(vm.m.mem, toPointer(last) + int(p.calleeAt), 8, 8, callee)
    if result.failed: return
    if not callee.init: return unsetValue("the field callee of the frame", callee)
    if callee.bits == 0'u64: return
  if vm.m.noAllocRuns > 0 and HeapOp(p.fn) in {HeapAlloc, HeapAlloc0, HeapRealloc, HeapReallocOrFree}:
    result = mayAllocate(vm, "a heap block of " & plural(cast[int](last.bits), "byte") & " is allocated")
    if result.failed: return
  if vm.m.faults.on and HeapOp(p.fn) in {HeapAlloc, HeapAlloc0, HeapRealloc, HeapReallocOrFree}: arm vm, pc
  if vm.ordered: vm.threads.orders.loops[vm.threads.current].progress = true
  if vm.growth.on and vm.watch and HeapOp(p.fn) in {HeapRealloc, HeapReallocOrFree}: noteResize vm, pc, args[n-2], last
  if vm.watch and HeapOp(p.fn) in {HeapFree, HeapFreeFrame, HeapRealloc, HeapReallocOrFree}:
    result = noteRelease(vm, toPointer(if HeapOp(p.fn) in {HeapFree, HeapFreeFrame}: last else: args[n-2]))
    if result.failed: return
  case HeapOp(p.fn)
  of HeapAlloc:
    let site = heapSite(vm, pc)
    if vm.m.mem.marksRefs and p.name == "allocFixed": vm.m.mem.nextIsRef = true     # see `allocatesRef`
    result = heapAlloc(vm.m, cast[int](last.bits), false, site, dest)
  of HeapAlloc0: result = heapAlloc(vm.m, cast[int](last.bits), true, heapSite(vm, pc), dest)
  of HeapFree, HeapFreeFrame: result = heapFree(vm.m, toPointer(last), heapSite(vm, pc))
  of HeapSize: result = heapSize(vm.m, toPointer(last), dest)
  of HeapRealloc: result = heapRealloc(vm.m, toPointer(args[n-2]), cast[int](last.bits), heapSite(vm, pc), dest)
  of HeapReallocOrFree:
    result = heapRealloc(vm.m, toPointer(args[n-2]), cast[int](last.bits), heapSite(vm, pc), dest, true)
  of HeapNothing, HeapInUse, HeapZero, HeapDone: result = ok()
  if vm.m.faults.armed: vm.m.faults.armed = false
  if vm.watch and HeapOp(p.fn) in {HeapAlloc, HeapAlloc0, HeapRealloc, HeapReallocOrFree} and not result.failed: noteNewBlock vm, pc, dest

proc takeVariable(vm: var Vm; a: AggParam; r: Regs; pc, count: int; kinds: int32): Failure =
  ## The arguments from register `a.reg` on go to memory, each into 8 bytes. The register gets the address, the next
  ## one has the address for the result, which is behind the arguments.
  let first = int(a.reg)
  let resultAt = r[max(count, first)]
  let call = if kinds == 0'i32: NoSite else: userSite(vm.m, vm.frames[vm.frames.len-1].p, pc)
  let site = argSite(vm.m.args, vm.m.mem, a.site, kinds, first, call)
  let list = allocateVariable(vm.m.mem, 8 * max(count - first, 0), 8, StackVar, site)
  result = ok()
  for i in first ..< count:
    let place = list + 8 * (i - first)
    result = if r[i].init: storeScalar(vm.m.mem, place, 8, 8, r[i]) else: partlyStored(vm.m, place, 8, 8, r[i])
    if result.failed: return
  r[first] = toScalar(list)
  r[first + 1] = resultAt

proc takeAggregates(vm: var Vm; p: ProcPtr; r: Regs; pc, count: int; kinds = 0'i32): Failure =
  ## The aggregate parameters arrive as addresses. The proc gets copies of those that `borrowParams` did not spare.
  result = ok()
  for i in 0 ..< p.aggParams.len:
    let a = p.aggParams[i]
    if a.size == VariableArguments:
      result = takeVariable(vm, a, r, pc, count, kinds)
      if result.failed: return
      continue
    if not r[int(a.reg)].init: return unsetValue("an uninitialised value is used as an address", r[int(a.reg)])
    var v = toPointer(r[int(a.reg)])
    result = allocateCopy(vm.m.mem, toPointer(r[int(a.reg)]), int(a.size), int(a.align), a.site, v)
    if not result.failed and vm.watch:
      result = noteAccess(vm, pc, toPointer(r[int(a.reg)]), int(a.size), false, false)
    if result.failed: return
    r[int(a.reg)] = toScalar(v)
  for i in 0 ..< p.borrowed.len:
    let a = p.borrowed[i]
    if not r[int(a.reg)].init: return unsetValue("an uninitialised value is used as an address", r[int(a.reg)])
    if a.size > 0'i64:
      result = checkRead(vm.m.mem, toPointer(r[int(a.reg)]), int(a.size), int(a.align))
      if not result.failed and vm.watch:   # C copies it here
        result = noteAccess(vm, pc, toPointer(r[int(a.reg)]), int(a.size), false, false)
      if result.failed: return

proc hasAggregates(p: ProcPtr): bool {.inline.} = p.aggParams.len > 0 or p.borrowed.len > 0

proc hasRoom(vm: Vm; p: ProcPtr; base: int): bool {.inline.} =
  base + int(p.nregs) + 1024 <= vm.regCount and vm.frames.len < MaxFrames

proc addFrame(vm: var Vm; p: ProcPtr; r: Regs; base, pc: int; dest: int32) {.inline.} =
  for i in p.clearLo ..< p.clearHi: r[int(i)] = unset()
  goOnAt vm, pc + 1
  vm.frames.add Frame(p: p, base: base, pc: 0, dest: dest)

proc enter(vm: var Vm; p: ProcPtr; base, pc: int; dest: int32; count = 0; kinds = 0'i32): Failure =
  ## Makes the frame of `p`, its arguments are at `base`. Only a C function with variable arguments needs `count` and
  ## `kinds`.
  if not hasRoom(vm, p, base):
    return failure(TooDeep, "the calls are " & $vm.frames.len & " deep, lengi cannot run more")
  let r = offset(vm.regs, base)
  result = ok()
  if hasAggregates(p): result = takeAggregates(vm, p, r, pc, count, kinds)
  if not result.failed: addFrame vm, p, r, base, pc, dest

proc procBehind(vm: Vm; value: Scalar; sig: Sig; id: var int32): Failure =
  ## The proc a pointer points to.
  if not value.init: return unsetValue("call through an uninitialised proc pointer", value)
  let v = toScalar(settled(vm.m.mem, toPointer(value)))
  if v.bits == 0'u64: return failure(BadCall, "call of a nil proc")
  id = vm.m.procOfAlloc.getOrDefault(int32(v.prov), -1'i32)
  if id < 0'i32 or vm.m.procs[id].address.address != v.bits:
    return failure(BadCall, "the pointer does not point to a proc", v.prov)
  if vm.m.procs[id].anySig:
    vm.m.procs[id].sig = sig
    vm.m.procs[id].anySig = false
  let problem = checkSignature(sig, vm.m.procs[id].sig)
  if problem.len > 0: return failure(BadCall, vm.m.procs[id].name & ": " & problem)
  result = ok()

proc lastTarget(vm: Vm; value: Scalar; sig: int): int32 {.inline.} =
  ## The proc behind the pointer if the last call with this signature had the same one, else -1.
  result = vm.m.sigs[sig].accepted - 1'i32
  if result >= 0'i32:
    let known = vm.m.procs[result].address
    if not value.init or value.bits != known.address or value.prov != known.prov: result = -1'i32

proc releaseSlots(vm: var Vm; r: Regs; first, last: int32; site: Site) =
  for i in first ..< last:
    if r[int(i)].prov != NoAlloc:
      if vm.watch and not vm.raced.failed: vm.raced = noteRelease(vm, toPointer(r[int(i)]))
      discard release(vm.m.mem, toPointer(r[int(i)]), StackVar, site)
      r[int(i)] = unset()

proc procPtr(m: Machine; id: int32): ProcPtr {.noinline.} =
  ## A call, because an inlined `addr` of this path is taken again later by an optimised build of the compiler, when
  ## `procs` may have moved. See findings/addr-of-ref-content.nim.
  addr m.procs[int(id)][]

proc hasVars(p: ProcPtr): bool {.inline.} =
  p.slotHi > p.slotLo or p.tempHi > p.tempLo or p.aggParams.len > 0

proc leave(vm: var Vm; p: ProcPtr; r: Regs; pc: int) =
  let site = userSite(vm.m, p, pc)
  releaseSlots vm, r, p.slotLo, p.slotHi, site
  releaseSlots vm, r, p.tempLo, p.tempHi, site
  for i in 0 ..< p.aggParams.len:
    releaseSlots vm, r, p.aggParams[i].reg, p.aggParams[i].reg + 1'i32, site

proc newVariable(vm: var Vm; info: int): Scalar =
  toScalar(allocateVariable(vm.m.mem, int(vm.m.vars[info].size), int(vm.m.vars[info].align), StackVar,
                            vm.m.vars[info].site))

proc setStop(vm: var Vm) =
  vm.stopAt = if vm.opts.maxSteps > 0'i64: vm.opts.maxSteps else: high(int64)
  if vm.threads.alive > 1 and not vm.ordered:
    let turn = if vm.threads.plan.way == Followed: stepsToStop(vm.threads, vm.steps)
               else: int64(2 + below(vm.threads, Quantum - 1))      # a call that is done again is the first one
    vm.stopAt = min(vm.stopAt, vm.steps + turn)
  if anyArrived(): vm.stopAt = min(vm.stopAt, vm.steps + 2'i64)   # its handler has to wait a little

proc switchTo(vm: var Vm; next: int) =
  ## Puts the frames of another thread into `vm.frames`.
  let old = vm.threads.current
  let stack = Stack(frames: vm.frames, regs: vm.regs)
  if isEnded(vm.threads, old): vm.spareStacks.add stack
  else: vm.stacks[old] = stack
  vm.frames = vm.stacks[next].frames
  vm.regs = vm.stacks[next].regs
  vm.stacks[next] = Stack(frames: noFrames(), regs: nil)
  vm.threads.list[old].errno = vm.host.errno
  vm.host.errno = vm.threads.list[next].errno
  vm.regCount = if next == 0: RegCount else: ThreadRegCount
  turn vm.threads, next, vm.steps
  vm.m.mem.loans.thread = int32(next)

proc stillRuns(frames: Frames; depth: int): bool =
  frames.len >= depth and frames[depth-1].dest == HandlerDest

proc forgetEndedHandlers(vm: var Vm) =
  for i in countdown(vm.signals.running.len - 1, 0):
    let r = vm.signals.running[i]
    let runs = if r.thread == vm.threads.current: stillRuns(vm.frames, r.depth)
               else: stillRuns(vm.stacks[r.thread].frames, r.depth)
    if not runs: vm.signals.running.delete i

proc enterHandler(vm: var Vm; sig: int32; h: Handler): Failure =
  ## On top of the frame that runs now. A call where the thread waited is done again afterwards.
  let again = interrupt(vm.threads, vm.frames.len, h.restart)
  let top = vm.frames[vm.frames.len-1]
  let next = if again: top.pc - 1 else: top.pc
  let base = freeRegister(vm)
  var id = -1'i32
  let number32 = Ty(kind: TInt, size: 4'i64, align: 4'i32, cur: default(Cursor))
  let sig32 = Sig(params: @[number32], ret: voidTy(), varargs: false)
  result = findRunnable(vm, h.target, sig32, "a signal handler that is", id)
  if result.failed: return
  let p = procPtr(vm.m, id)
  if runPending(vm, base) != Done: return vm.failure
  vm.regs[base] = number(int(sig))
  result = enter(vm, p, base, next - 1, HandlerDest)
  started vm.signals, sig, h, vm.threads.current, vm.frames.len

proc isStopped(vm: var Vm): bool =
  vm.stoppedBy = stopSignal(vm.signals)
  result = vm.stoppedBy != 0'i32

proc leaveThread(vm: var Vm; value: Scalar)

proc waitingInTurn(vm: var Vm) =
  ## For the report of a deadlock: these threads have not started the call where they wait.
  for i in 0 ..< vm.threads.list.len:
    if vm.threads.orders.where[i] == AtPoint:
      if i == vm.threads.current: inc vm.frames[vm.frames.len-1].pc
      else: inc vm.stacks[i].frames[vm.stacks[i].frames.len-1].pc

proc threadPlace(vm: Vm; thread: int; isBefore: bool): SrcPos

proc addTurn(vm: var Vm; next: int) {.noinline.} =
  ## The thread `lastTurn` has stopped, and `next` goes on.
  let old = vm.lastTurn
  vm.lastTurn = next
  let chosen = if vm.ordered: vm.threads.orders.plan.isOdd else: vm.threads.plan.isOdd
  if next == old and not chosen: return
  let waits = isWaiting(vm.threads, old)
  var turn = Turn(text: threadName(old), pos: noPos(), after: ", " & threadName(next) & " goes on", chosen: chosen)
  if isEnded(vm.threads, old) or vm.ordered and vm.threads.orders.where[old] == Over: turn.text.add " has ended"
  else:
    turn.text.add (if waits: " waits at" else: " stops before")
    turn.pos = threadPlace(vm, old, not waits)
  vm.turns.add turn

proc tellChoice(vm: var Vm; pc: int; what: string) {.noinline.} =
  ## An operation of the running thread has not its usual result.
  if not vm.opts.tellsTurns: return
  goOnAt vm, pc
  vm.turns.add Turn(text: threadName(vm.threads.current) & ": " & what & " at",
                    pos: threadPlace(vm, vm.threads.current, true), after: "", chosen: true)

proc tellTurn(vm: var Vm; next: int) =
  if vm.opts.tellsTurns: addTurn vm, next

proc nextTurn(vm: var Vm): Outcome =
  ## What `schedule` does for --all-orders.
  while true:
    let next = nextInOrder(vm.threads, vm.m, vm.steps)
    if next == NothingLeft: return Back
    if next < 0:
      let n = vm.threads.alive
      waitingInTurn vm
      vm.threads.orders.stuck = true
      vm.failure = failure(Deadlock, if n == 1: "the only thread waits for " & reason(vm.threads, vm.threads.current)
                                     else: "all " & $n & " threads wait")
      return Failed
    if vm.threads.orders.granted: tellTurn vm, next
    if next != vm.threads.current: switchTo vm, next
    if vm.frames.len > 0:
      setStop vm
      return Done
    vm.threads.orders.granted = false
    if next == vm.parked: return Back
    leaveThread vm, vm.threads.orders.results[next]
    vm.threads.orders.where[next] = Over

proc schedule(vm: var Vm): Outcome {.noinline.} =
  ## Puts the frames of the next thread into `vm.frames`.
  if vm.fixed > 0:
    vm.failure = failure(Unsupported, "a thread waits while lengi sets an initial value or flushes the output")
    return Failed
  if isStopped(vm): return Stopped
  if vm.ordered: return nextTurn(vm)
  if vm.threads.alive == 0:   # the thread that called `fork` was not the main one
    vm.host.exited = true
    vm.host.exitCode = 0
    return Exited
  if vm.signals.running.len > 0: forgetEndedHandlers vm
  if anyArrived():
    var h = noHandler()
    let sig = take(vm.signals, h)
    if sig > 0'i32:
      let receiving = receiver(vm.threads)
      if receiving != vm.threads.current: switchTo vm, receiving
      let f = enterHandler(vm, sig, h)
      if f.failed: discard stop(vm, vm.frames[vm.frames.len-1].pc - 1, f)
      setStop vm
      return (if f.failed: Failed else: Done)
  let old = vm.threads.current
  let next = nextThread(vm.threads, vm.signals, vm.steps)
  if next == SignalCame: return schedule(vm)
  if next < 0:
    let n = vm.threads.alive
    vm.failure = failure(Deadlock, if n == 1: "the only thread waits for " & reason(vm.threads, old)
                                   elif n == 2: "both threads wait"
                                   else: "all " & $n & " threads wait")
    return Failed
  if next != old or vm.threads.plan.isOdd: tellTurn vm, next
  if next != old: switchTo vm, next
  setStop vm
  result = Done

proc hasThreadVar(vm: Vm; index: int): bool {.inline.} =
  let me = vm.threads.current
  index < vm.threads.list[me].tls.len and vm.threads.list[me].tls[index].prov != NoAlloc

proc newThreadVar(vm: var Vm; index: int): Outcome {.noinline.} =
  let me = vm.threads.current
  while vm.threads.list[me].tls.len <= index:
    vm.threads.list[me].tls.add nilPointer()
  let s = vm.m.threadVars[index]
  let g = newGlobal(vm.m, s)
  vm.threads.list[me].tls[index] = g.address
  initGlobal vm.m, s, g
  result = runPending(vm, freeRegister(vm))

proc noteThreadVars(vm: var Vm) =
  ## Which blocks the variables of the running thread have, for the advice in a report about a leak.
  let me = vm.threads.current
  var seen = noneSeen(vm.m.mem)
  for i in 0 ..< vm.threads.list[me].tls.len:
    let variable = vm.threads.list[me].tls[i].prov
    if variable != NoAlloc:
      let blocks = references(vm.m.mem, variable, seen)
      for k in 0 ..< blocks.len: vm.endedVars[blockNumber(vm.m.mem, blocks[k])] = i

proc makeReport(vm: Vm): Report {.noinline.}
proc foundKey(vm: Vm): uint64

proc heldLock(vm: var Vm; held: HeldLock): Failure =
  vm.heldAtEnd = held
  result = failure(LockKept, threadName(vm.threads.current) & " ends and still holds " &
                             title(vm.m.mem, held.lock.prov), held.lock.prov)

proc checkLocks(vm: var Vm; pc: int): Failure {.noinline.} =
  ## Before the running thread ends, its frames are still there. A lock whose memory is gone blocks nobody.
  result = ok()
  let me = vm.threads.current
  let own = ownLocks(vm.threads)
  for held in own:
    if isAlive(vm.m.mem, held.lock.prov): return heldLock(vm, held)
  goOnAt vm, pc + 1
  let left = locksOf(vm.threads.races.order, me)
  for held in left:
    vm.failure = heldLock(vm, held)
    vm.abandoned.add Abandoned(thread: me, held: held, report: makeReport(vm), key: foundKey(vm))
  vm.failure = ok()

proc isAbandoned(vm: Vm; a: Abandoned): bool =
  result = false
  if not isAlive(vm.m.mem, a.held.lock.prov): return
  for held in locksOf(vm.threads.races.order, a.thread):
    if held.lock.address == a.held.lock.address: return true

proc noteThreadEnd(vm: var Vm) =
  ## The end of a thread variable counts as a write, as that of any other one.
  if not vm.watch or vm.threads.current == 0: return
  let me = vm.threads.current
  for i in 0 ..< vm.threads.list[me].tls.len:
    let p = vm.threads.list[me].tls[i]
    if p.prov != NoAlloc and not vm.raced.failed: vm.raced = noteRelease(vm, p)

proc leaveThread(vm: var Vm; value: Scalar) =
  ## The end of a thread that is not the main one. Its thread variables are gone.
  let me = vm.threads.current
  if vm.opts.leaks: noteThreadVars vm
  for i in 0 ..< vm.threads.list[me].tls.len:
    if vm.threads.list[me].tls[i].prov != NoAlloc:
      discard release(vm.m.mem, vm.threads.list[me].tls[i], Global, vm.host.site)
  vm.threads.list[me].tls = @[]
  endThread vm.threads, value

proc endOfThread(vm: var Vm; value: Scalar) =
  ## Its frames are gone. With --all-orders the end waits for its turn, see `nextTurn`.
  if vm.ordered:
    let me = vm.threads.current
    vm.threads.orders.results[me] = value
    arrive vm.threads.orders, me, endPoint(vm.threads, me)
  else: leaveThread vm, value

proc programFrame(vm: Vm): int =
  ## The innermost frame that is not in the library.
  result = vm.frames.len - 1
  while result > 0:
    let p = vm.frames[result].p
    if not p.spots[positionIndex(vm.m, p, callPc(vm.frames[result]))].userInLib: return
    dec result

proc libraryCreates(vm: Vm): bool =
  ## A thread is created. Did the program call `create` of rawthreads.nim or `pthread_create`, or was it another module
  ## of the standard library?
  var i = vm.frames.len - 1
  while i > 0 and posOf(vm.m.prog, vm.frames[i].p.decl).file.endsWith("/std/rawthreads.nim"): dec i
  result = isLibrary(posOf(vm.m.prog, vm.frames[i].p.decl))

proc findRunnable(vm: var Vm; value: Scalar; sig: Sig; user: string; id: var int32): Failure =
  ## The proc behind a pointer, ready to run. `user` is what lengi runs it for.
  result = procBehind(vm, value, sig, id)
  if result.failed: return
  if vm.m.procs[id].kind != LengProc: return failure(Unsupported, user & " the C function " & vm.m.procs[id].name)
  if not vm.m.procs[id].ready: prepare vm.m, id

proc clearVariables(p: ProcPtr; r: Regs) =
  ## Those in memory do not exist yet.
  for i in p.clearLo ..< p.clearHi: r[int(i)] = unset()

proc createThread(vm: var Vm; a: Regs; pc: int): Failure =
  result = checkArgs(FnPthreadCreate, a, 4)
  if result.failed: return
  var id = -1'i32
  let any = Ty(kind: TPtr, size: 8'i64, align: 8'i32, cur: default(Cursor))
  result = findRunnable(vm, a[2], Sig(params: @[any], ret: any, varargs: false), "a thread that runs", id)
  if result.failed: return
  var detached = false
  result = startsDetached(vm.m, toPointer(a[1]), detached)
  if result.failed: return
  let p = procPtr(vm.m, id)
  goOnAt vm, pc + 1
  if runPending(vm, freeRegister(vm)) != Done: return vm.failure
  var stack = Stack(frames: noFrames(), regs: nil)
  if vm.spareStacks.len > 0: stack = vm.spareStacks.pop()
  else: stack.regs = cMalloc(ThreadRegCount * sizeof(Scalar))
  let regs = stack.regs
  if regs == nil: return failure(Unsupported, "no memory for another thread")
  let maker = programFrame(vm)
  let me = addThread(vm.threads, vm.frames[maker].p, vm.frames[maker].pc - 1, libraryCreates(vm), detached)
  regs[0] = a[3]
  clearVariables p, regs
  stack.frames.add Frame(p: p, base: 0, pc: 0, dest: -1'i32)
  vm.stacks.add stack
  result = storeScalar(vm.m.mem, toPointer(a[0]), 8, 8, threadId(me))
  setWatch vm

type
  CCall = object
    id: int32
    skipped: int      ## arguments in front of its own

proc realCall(id: int32; a: Regs; n: int): CCall =
  ## `syscall(number, ...)` is the call with that number, on x86-64.
  result = CCall(id: id, skipped: 0)
  if id == int32(ord(FnSyscall)) and n > 0 and a[0].init:
    result.skipped = 1
    case int(a[0].bits)
    of 186: result.id = int32(ord(FnGettid))
    of 202: result.id = int32(ord(FnFutex))
    of 217: result.id = int32(ord(FnGetdents))
    of 318: result.id = int32(ord(FnGetrandom))
    else: result = CCall(id: id, skipped: 0)

proc testCall(vm: var Vm; fn: CCall; a: Regs; dest: var Scalar): Failure
proc testHooks(vm: var Vm; index: int; value: Scalar): Outcome {.noinline.}
proc describeTest(vm: Vm; r: var Report)
proc testLaws(vm: var Vm; index: int): Outcome {.noinline.}
proc compareResults(vm: var Vm) {.noinline.}

proc runOnce(vm: var Vm; a: Regs; pc: int; act: var Action): Failure =
  var id = -1'i32
  var run = false
  result = mustRunOnce(vm.threads, vm.m, toPointer(a[0]), act, run)
  if result.failed or not run: return
  result = findRunnable(vm, a[1], Sig(params: @[], ret: voidTy(), varargs: false), "pthread_once with", id)
  if result.failed: return
  let p = procPtr(vm.m, id)
  let free = freeRegister(vm)
  goOnAt vm, pc + 1
  if runPending(vm, free) != Done: return vm.failure
  result = enter(vm, p, free, pc - 1, -1'i32)   # it does the call again after the proc

proc exitThread(vm: var Vm; a: Regs; pc: int; act: var Action): Failure =
  if vm.threads.current == 0: return failure(Unsupported, "pthread_exit in the main thread")
  if vm.fixed > 0: return failure(Unsupported, "pthread_exit while lengi sets an initial value")
  result = checkArgs(FnPthreadExit, a, 1)
  if not result.failed: result = checkLocks(vm, pc)
  if result.failed: return
  for i in countdown(vm.frames.len - 1, 0):
    let f = vm.frames[i]
    leave vm, f.p, offset(vm.regs, f.base), callPc(f)
  noteThreadEnd vm
  if vm.raced.failed: return vm.raced   # the report still needs the frames
  vm.frames.len = 0
  endOfThread vm, a[0]
  act = Wait

proc fileCall(vm: var Vm; fn: CCall; a: Regs; n, pc: int; dest: var Scalar; act: var Action): Failure =
  ## What is sent is read before the call orders the threads, what arrives is written after it.
  let f = CFn(fn.id)
  let sends = f in Senders
  result = ok()
  let isFirst = vm.threads.list[vm.threads.current].moved == 0     # else a part is sent already
  if vm.watch and sends and isFirst and a[1].init and a[2].init: result = noteTransfer(vm, pc, f, a, 0)
  let polls = vm.watch and f == FnPoll and a[0].init and a[1].init
  if polls: result = notePoll(vm, pc, a, false)
  if result.failed: return
  if isIoCall(fn.id): result = ioCall(vm.threads, vm.m, vm.host, f, a, n, vm.host.elapsed, dest, act)
  elif f in {FnRead, FnReadv, FnWrite, FnWritev} and a[0].init and mustWait(vm.threads, f, a):
    if isCut(vm.threads): endWait vm.threads, vm.m, vm.host, dest
    else: act = waitForFile(vm.threads, f, a)
  elif sendsInParts(vm.threads, f, a):
    let file = if vm.watch: fileClock(int32Of(a[0])) else: AnyFile
    result = writeInParts(vm.threads, vm.m, vm.host, f, a, dest, act)
    if not result.failed: noteFile vm.threads, f, a, dest, file     # the reader may have got a part of it
  else:
    let file = if vm.watch and a[0].init: fileClock(int32Of(a[0])) else: AnyFile     # before `close`
    result = callC(vm.m, vm.host, fn.id, a, n, dest)
    finished vm.threads
    if not result.failed: noteFile vm.threads, f, a, dest, file
  if vm.watch and not sends and act == Go and not result.failed:
    vm.growth.outside = true
    result = if polls: notePoll(vm, pc, a, true) else: noteTransfer(vm, pc, f, a, cast[int](dest.bits))
    vm.growth.outside = false

proc otherProcess(vm: var Vm; f: CFn; a: Regs; n, pc: int; dest: var Scalar; act: var Action): Failure =
  var again = vm.opts.restart
  again.options.add "--seed:" & $vm.opts.seed
  result = processCall(vm.family, vm.threads, vm.signals, vm.m, vm.host, f, a, n, again, dest, act)
  if f == FnFork and vm.family.isChild and not result.failed and dest.bits == 0'u64:
    vm.m.faults.on = false
    goOnAt vm, pc + 1
    let maker = vm.frames[programFrame(vm)]
    vm.forkedAt = maker.p.positions[positionIndex(vm.m, maker.p, maker.pc - 1)].userPos

proc waits(vm: Vm; id: int32): bool {.inline.} =
  ## The call may let another thread run.
  mayWait(id) or
    isFileCall(id) and vm.fixed == 0 and (vm.threads.alive > 1 or vm.threads.fromOutside or hasInner(vm.threads.files))

proc noteLock(vm: var Vm; f: CFn; a: Regs; pc: int): Failure =
  ## A lock is memory as well: its use counts as an atomic read, and its beginning and end as a write.
  result = ok()
  if not vm.watch: return
  template touch(lock: Scalar; write: bool): Failure {.untyped.} =
    if checkRead(vm.m.mem, toPointer(lock), 8, 1).failed: ok()   # the call reports it
    else: noteAccess(vm, pc, toPointer(lock), 8, write, not write)
  case f
  of FnMutexInit, FnMutexDestroy, FnCondInit, FnCondDestroy, FnRwLockInit, FnRwLockDestroy:
    result = touch(a[0], true)
  of FnMutexLock, FnMutexTryLock, FnMutexUnlock, FnRwLockRead, FnRwLockTryRead, FnRwLockWrite, FnRwLockTryWrite,
     FnRwLockUnlock, FnCondSignal, FnCondBroadcast:
    result = touch(a[0], false)
  of FnCondWait, FnCondTimedWait:
    # a thread that was woken needs only the mutex, the condition variable may be gone
    if isFirstTry(vm.threads): result = touch(a[0], false)
    if not result.failed: result = touch(a[1], false)
  else: discard

proc blockingCall(vm: var Vm; fn: CCall; a: Regs; n, pc: int; dest: var Scalar; act: var Action): Failure =
  ## `n`: the number of arguments.
  let f = CFn(fn.id)
  act = Go
  dest = number(0)
  resume vm.threads, vm.frames.len
  if isIoCall(fn.id) or isFileCall(fn.id): return fileCall(vm, fn, a, n, pc, dest, act)
  if isProcessCall(fn.id): return otherProcess(vm, f, a, n, pc, dest, act)
  if isSignalCall(fn.id):
    result = signalCall(vm.signals, vm.m, vm.host, f, a, n, dest)
    if vm.signals.used: vm.threads.fromOutside = true
    return
  case f
  of FnPthreadCreate:
    result = createThread(vm, a, pc)
    act = Pass
  of FnPthreadOnce: result = runOnce(vm, a, pc, act)
  of FnStackWord: result = stackCall(vm, f, a, dest)
  of FnIsVariable:
    result = ok()
    dest = number(int(isVariable(vm.m.mem, toPointer(a[0]))))
  of FnPthreadExit: result = exitThread(vm, a, pc, act)
  else:
    result = checkArgs(f, a, checkedArgCount(f))
    if result.failed: return
    let raced = noteLock(vm, f, a, pc)     # before an unlock lets others go on
    result = threadCall(vm.threads, vm.m, vm.host, f, a, n, vm.host.elapsed, dest, act)
    if raced.failed and not result.failed: result = raced
    if f == FnPthreadJoin: setWatch vm

proc plainCall(vm: var Vm; id: int32; a: Regs; n, pc: int; dest: var Scalar): Failure =
  ## A C function that does not let other threads run.
  result = ok()
  if not vm.watch: return callC(vm.m, vm.host, id, a, n, dest)
  if vm.growth.on and CFn(id) in {FnRealloc, FnMiRealloc} and a[0].init and a[1].init: noteResize vm, pc, a[0], a[1]
  result = noteHeap(vm, CFn(id), a)
  if result.failed: return
  vm.m.touches.shrink 0
  vm.m.notesTouches = CFn(id) notin {FnGetenv, FnSetenv, FnUnsetenv}   # a C library may have a lock for them
  result = callC(vm.m, vm.host, id, a, n, dest)
  vm.m.notesTouches = false
  if result.failed: return
  if CFn(id) in {FnMalloc, FnCalloc, FnRealloc, FnAlignedAlloc, FnMiMalloc, FnMiCalloc, FnMiRealloc}:
    noteNewBlock vm, pc, dest
  vm.growth.outside = not (isStringCall(id) or CFn(id) in {FnMemcpy, FnMemmove, FnMemset, FnSprintf, FnSnprintf})
  result = noteTouches(vm, pc)
  vm.growth.outside = false

proc addState(vm: var Vm; state: var seq[Scalar]; slots: seq[AllocId]; v: Scalar) =
  ## An address in a variable of the thread counts as number of the variable and offset, because a variable in the body
  ## of a loop has another address each time.
  var v = v
  v.prov = unbound(vm.m.mem, toPointer(v)).prov
  if v.prov != NoAlloc:
    let i = slots.find(v.prov)
    if i >= 0:
      var base, size = 0'u64
      bounds vm.m.mem, v.prov, base, size
      v = Scalar(bits: v.bits - base, prov: AllocId(-2'i32 - int32(i)), init: v.init)
  state.add v

proc addSlots(r: Regs; first, last: int32; slots: var seq[AllocId]) =
  for i in first ..< last:
    if r[int(i)].prov != NoAlloc: slots.add r[int(i)].prov

proc localState(vm: var Vm; pc: int): seq[Scalar] =
  ## All that decides what the running thread does next, apart from what it reads from other memory. Empty when it is
  ## too much.
  const Most = 4096
  var slots: seq[AllocId] = @[]
  result = @[]
  for i in 0 ..< vm.frames.len:
    let p = vm.frames[i].p
    let r = offset(vm.regs, vm.frames[i].base)
    addSlots r, p.slotLo, p.slotHi, slots
    addSlots r, p.tempLo, p.tempHi, slots
    for a in p.aggParams: addSlots r, a.reg, a.reg + 1'i32, slots
  for i in 0 ..< vm.frames.len:
    let p = vm.frames[i].p
    let r = offset(vm.regs, vm.frames[i].base)
    result.add number(cast[int](p))
    result.add number(if i == vm.frames.len - 1: pc else: vm.frames[i].pc)
    if result.len + int(p.nregs) > Most: return @[]
    for k in 0 ..< int(p.nregs): addState vm, result, slots, r[k]
  for id in slots:
    var base, size = 0'u64
    bounds vm.m.mem, id, base, size
    if result.len + int(size shr 3) > Most: return @[]
    var at = 0'u64
    while at < size:
      let n = if size - at >= 8'u64: 8 else: 1
      var v = unset()
      if loadScalar(vm.m.mem, Pointer(address: base + at, prov: id), n, 1, v).failed: return @[]
      addState vm, result, slots, v
      at += uint64(n)
  let me = vm.threads.current
  for i in 0 ..< vm.threads.orders.loops[me].written.len:
    let id = vm.threads.orders.loops[me].written[i]
    var base, size = 0'u64
    bounds vm.m.mem, id, base, size
    if size > 0'u64 and slots.find(id) < 0: vm.threads.orders.loops[me].progress = true

proc mustWaitForTurn(vm: var Vm; p: Point): bool =
  ## The running thread is before the operation `p`. False when it has its turn.
  if vm.threads.orders.granted:
    vm.threads.orders.granted = false
    return false
  result = not isLocal(p)
  if result: arrive vm.threads.orders, vm.threads.current, p

proc atomicTurn(vm: var Vm; pc: int; op: IntrinsicOp; a: Regs; size: int): bool =
  if vm.threads.orders.granted:
    vm.threads.orders.granted = false
    return false
  if isQuiet(vm) or not a[0].init: return false
  let p = pointOf(op, a, size, settled(vm.m.mem, toPointer(a[0])))
  if op != AtomicThreadFenceOp:
    let state = localState(vm, pc)
    comesToRead vm.threads.orders, vm.threads.current, state
  result = mustWaitForTurn(vm, p)

proc lockTurn(vm: var Vm; event: LockEvent; address: Scalar): bool =
  result = false
  if not vm.watch or event notin {LockWanted, LockGiven} or not address.init: return
  let p = settled(vm.m.mem, toPointer(address))
  let isOwner = isHeld(vm.threads.races.order, vm.threads.current, p.address)
  if mustWaitForTurn(vm, lockPoint(event, p, isOwner)): return true
  vm.quiet = vm.frames.len
  vm.quietProc = vm.frames[vm.frames.len-1].p
  vm.threads.orders.loops[vm.threads.current].progress = true

proc stopsBefore(vm: var Vm): bool {.noinline.} =
  ## Another thread may run before this operation.
  if vm.threads.plan.way == Followed: result = stopsHere(vm.threads, vm.steps)
  else:
    result = vm.pauseNow or below(vm.threads, AtomicSwitch) == 0
    if vm.pauseNow: pause vm.threads, vm.steps
  if not result: return
  vm.pauseNow = false
  vm.atomicNow = true       # the operation comes first when this thread runs again
  vm.threads.why = OnAtomic

proc countOperation(vm: var Vm) {.noinline.} =
  countOperation vm.threads
  if vm.threads.plan.way == Followed: setStop vm

type
  AfterCall = enum
    GoOn, Entered, Switch, Leave, Fail   ## Entered: the frame of another proc is on top now

proc callTurn(vm: var Vm; id: int32; a: Regs; pc: int; act: var AfterCall): bool =
  ## Before a C function. True when it must not run now.
  result = false
  let f = CFn(id)
  let me = vm.threads.current
  let effect = effectOf(vm.threads.orders, f, a)
  if effect == Refused:
    discard stop(vm, pc, failure(Unsupported, $f & " with --all-orders"))
    act = Fail
    return true
  if not vm.watch: return
  if effect == Shared and a[0].init and not isQuiet(vm) and mustWaitForTurn(vm, pointOf(vm.threads, f, a)):
    goOnAt vm, pc
    act = Switch
    return true
  if isFutexWait(f, a): hasRead vm.threads.orders, me, false
  elif not isRepeatable(f, a): vm.threads.orders.loops[me].progress = true

const HeapFunctions = {FnMalloc, FnMiMalloc, FnCalloc, FnMiCalloc, FnRealloc, FnMiRealloc, FnFree, FnMiFree, FnMemalign,
                       FnAlignedAlloc, FnStrdup, FnStrndup, FnFopen, FnFdopen, FnFclose}
const AllocFunctions = {FnMalloc, FnMiMalloc, FnCalloc, FnMiCalloc, FnRealloc, FnMiRealloc, FnMemalign, FnAlignedAlloc}

proc noteFailedCheck(vm: var Vm) {.noinline.}

proc fetchText(m: Machine; address: Pointer; n: int; dest: var Text): bool =
  ## False if some byte cannot be read, which is no error here.
  result = true
  for i in 0 ..< min(n, MaxText):
    var c = unset()
    if loadScalar(m.mem, address + i, 1, 1, c).failed or not c.init: return false
    dest.add chr(int(c.bits and 0xff'u64))

proc fetchString(m: Machine; address: Pointer; dest: var Text): bool =
  ## Of a `string` of the library, see system/stringimpl.nim there: a length byte and up to 14 characters, or 254 or 255
  ## and a pointer to the length, two more words and the characters.
  const
    Inline = 14
    Header = 24
  var first, more, len = unset()
  dest = emptyText()
  if loadScalar(m.mem, address, 1, 1, first).failed or not first.init: return false
  let n = int(first.bits and 0xff'u64)
  if n <= Inline: return fetchText(m, address + 1, n, dest)
  if loadScalar(m.mem, address + 8, 8, 8, more).failed or not more.init: return false
  if loadScalar(m.mem, toPointer(more), 8, 8, len).failed or not len.init: return false
  result = fetchText(m, toPointer(more) + Header, cast[int](len.bits), dest)

proc noteStrings(vm: Vm; t: TracePtr; a, b: Scalar) {.noinline.} =
  var x, y = emptyText()
  if a.init and b.init and fetchString(vm.m, toPointer(a), x) and
      fetchString(vm.m, toPointer(b), y): noteTexts t, x, y

proc noteBytes(vm: Vm; t: TracePtr; a: Regs) =
  ## Of `memcmp`.
  var x, y = emptyText()
  if a[0].init and a[1].init and a[2].init:
    let n = cast[int](a[2].bits)
    if fetchText(vm.m, toPointer(a[0]), n, x) and fetchText(vm.m, toPointer(a[1]), n, y): noteTexts t, x, y

proc makeReady(vm: var Vm; id: int32; free: int): Outcome {.noinline.} =
  ## Makes the code of a proc. The caller has set the `pc` of the frame on top.
  prepare vm.m, id
  result = if vm.m.pending.len > 0: runPending(vm, free) else: Done
  let b = vm.opts.batch
  if b != nil and result == Done: noteLearned b, vm.m.procs[id].sym

proc callReady(m: Machine; p: Proc) =
  ## Does now what the first call of each instruction does later.
  for i in 0 ..< p.code.len:
    if p.code[i].op == OpCall:
      let q = procPtr(m, p.code[i].a)
      if q.kind == LengProc and q.ready and not q.sig.varargs:
        p.code[i].imm = cast[int64](q)
        p.code[i].op = OpCallReady

proc learn(vm: var Vm; b: Batch) =
  ## Makes the code that the last run needed, so that the next one starts with it.
  var some = false
  for s in takeLearned(b):
    let id = procId(vm.m, s)
    if not vm.m.procs[id].ready and makeReady(vm, id, freeRegister(vm)) == Done:
      some = true
      learn b, vm.m.prog, vm.m.procs[id].decl
      for i in 0 ..< vm.m.procs[id].positions.len: fillPosition vm.m, procPtr(vm.m, id), i
  if some:
    for i in 0 ..< vm.m.procs.len: callReady vm.m, vm.m.procs[i]

proc divide(vm: var Vm) {.noinline.} =
  ## The program is about to do what the system can notice. From here each input gets its own process.
  let b = vm.opts.batch
  if b != nil:
    for i in 0 ..< vm.m.procs.len:
      if vm.m.procs[i].ready: learn b, vm.m.prog, vm.m.procs[i].decl
    while not runNext(b): learn vm, b

const
  ReadFailures = {FnRead, FnPread, FnReadv, FnRecv, FnRecvFrom}
  WriteFailures = {FnWrite, FnPwrite, FnWritev, FnFsync, FnFtruncate}
  SendFailures = {FnSend, FnSendTo, FnSendMsg}
  OpenFailures = {FnOpen, FnSocket, FnAccept, FnAccept4}
  CallFailures = ReadFailures + WriteFailures + SendFailures + OpenFailures + {FnConnect}

proc errorOf(f: CFn): int =
  ## What a failed call leaves in `errno`: an error that can happen at any time.
  const
    EIO = 5
    EMFILE = 24
    ENOSPC = 28
    EPIPE = 32
    ECONNRESET = when defined(macosx): 54 else: 104
    ECONNREFUSED = when defined(macosx): 61 else: 111
  if f in {FnRecv, FnRecvFrom}: ECONNRESET
  elif f in ReadFailures: EIO
  elif f in WriteFailures: ENOSPC
  elif f in SendFailures: EPIPE
  elif f == FnConnect: ECONNREFUSED
  else: EMFILE

proc refuses(vm: var Vm; id: int32; a: Regs; pc: int; value: var Scalar): bool {.noinline.} =
  ## With a count of the calls that may fail on purpose: true if this call of a file or socket function is the one.
  ## It is not made then. The three standard files are left alone, a program can do little about them.
  let f = CFn(id)
  result = false
  if f in AllocFunctions: arm vm, pc
  if f notin CallFailures: return
  if f notin {FnOpen, FnSocket} and a[0].init and a[0].bits <= 2'u64: return
  arm vm, pc
  vm.m.faults.armed = false
  result = fails(vm.m.faults, FailCall)
  if not result: return
  if vm.m.faults.calls.failed == 1:
    vm.m.faults.calls.site = int32(vm.host.site)
    vm.m.faults.calls.what = id
  setErrno vm.m, vm.host, errorOf(f)
  value = number(-1)

proc setJump(vm: var Vm; env: Scalar; pc: int; dest: int32): Failure =
  ## `setjmp`: the buffer gets the frame and the place that `longjmp` goes back to.
  ## On macOS it consists of numbers of 4 bytes, so nothing is asked of its address.
  result = ok()
  let depth = vm.frames.len
  if vm.frames[depth-1].mark == 0'i32:
    inc vm.lastMark
    vm.frames[depth-1].mark = vm.lastMark
  let words = [depth, int(vm.frames[depth-1].mark), pc + 1, int(dest)]
  for i in 0 ..< words.len:
    result = storeScalar(vm.m.mem, toPointer(env) + 8 * i, 8, 1, number(words[i]))
    if result.failed: return
  if dest >= 0'i32: offset(vm.regs, vm.frames[depth-1].base)[int(dest)] = number(0)

proc leaveAborts(vm: var Vm; depth: int) =
  ## `longjmp` goes back to this frame, out of the handlers above it, so their calls of `abort` do not end the program.
  for i in countdown(vm.aborts.len - 1, 0):
    if vm.aborts[i].thread == vm.threads.current and vm.aborts[i].depth >= depth: vm.aborts.delete i

proc jumpBack(vm: var Vm; a: Regs; pc: int): Failure =
  ## `longjmp`: the calls since `setjmp` end here.
  result = checkArgs(FnLongjmp, a, 2)
  if result.failed: return
  var words = [0, 0, 0, 0]
  for i in 0 ..< words.len:
    var x = unset()
    result = loadScalar(vm.m.mem, toPointer(a[0]) + 8 * i, 8, 1, x)
    if result.failed: return
    if not x.init: return failure(UninitUse, "longjmp uses a buffer that setjmp did not fill", a[0].prov)
    words[i] = cast[int](x.bits)
  if vm.fixed > 0: return failure(Unsupported, "longjmp while lengi sets an initial value")
  let value = int(a[1].bits and 0xffffffff'u64)
  let depth = words[0]
  if depth < 1 or depth > vm.frames.len or words[1] == 0 or int(vm.frames[depth-1].mark) != words[1]:
    return failure(BadCall, "longjmp to a function that has returned")
  goOnAt vm, pc + 1
  leaveAborts vm, depth
  while vm.frames.len > depth:
    let f = vm.frames[vm.frames.len-1]
    leave vm, f.p, offset(vm.regs, f.base), callPc(f)
    dec vm.frames.len
  goOnAt vm, words[2]
  if words[3] >= 0: offset(vm.regs, vm.frames[depth-1].base)[words[3]] = number(if value == 0: 1 else: value)

proc handleAbort(vm: var Vm; pc: int): AfterCall {.noinline.} =
  ## Runs the handler of the program if there is one, even while it runs already: `abort` lets the signal through. When it
  ## returns, `abort` is called again and ends the program.
  const Abort = 6'i32
  let me = AbortCall(thread: vm.threads.current, depth: vm.frames.len)
  result = GoOn
  if vm.fixed > 0 or not hasHandler(vm.signals, Abort): return
  for i in countdown(vm.aborts.len - 1, 0):       # only the newest one of the thread can be this call
    if vm.aborts[i].thread == me.thread:
      if vm.aborts[i].depth == me.depth: return
      break
  for i in countdown(vm.signals.running.len - 1, 0):       # what is left of a handler that had the place of the new one
    if vm.signals.running[i].thread == me.thread:
      if vm.signals.running[i].depth <= me.depth: break
      vm.signals.running.delete i
  vm.aborts.add me
  goOnAt vm, pc
  let f = enterHandler(vm, Abort, handlerOf(vm.signals, Abort))
  result = Entered
  if f.failed:
    discard stop(vm, pc, f)
    result = Fail

proc runC(vm: var Vm; id: int32; r: Regs; base, n, pc: int; dest: int32): AfterCall {.noinline.} =
  ## The arguments are in `n` registers from `base`. `dest` is the register for the result or -1. The next instruction
  ## extends the result to its type.
  let a = offset(r, base)
  vm.host.site = if CFn(id) in HeapFunctions: heapSite(vm, pc) else: blockSite(vm, pc)
  vm.host.elapsed = elapsed(vm.threads, vm.steps)
  vm.host.processorTime = processorTime(vm.steps)
  vm.host.threadTime = threadTime(vm.threads, vm.steps)
  let fn = realCall(id, a, n)
  let own = offset(a, fn.skipped)
  let frames = vm.frames.len
  if vm.m.noAllocRuns > 0 and CFn(fn.id) in HeapFunctions - {FnFree, FnMiFree, FnFclose}:
    let allowed = mayAllocate(vm, "the C function " & $CFn(fn.id) & " is called, which allocates on the heap")
    if allowed.failed:
      discard stop(vm, pc, allowed)
      return Fail
  if vm.ordered:
    var instead = GoOn
    if callTurn(vm, fn.id, own, pc, instead): return instead
  if vm.opts.batch != nil and not vm.divided and not isPrivate(fn.id):
    goOnAt vm, pc + 1
    vm.divided = true
    divide vm
  if vm.m.traced and fn.id == int32(ord(FnMemcmp)):
    let b = vm.opts.batch
    if b != nil: noteBytes vm, b.trace, own
  if fn.id == int32(ord(FnSetjmp)) or fn.id == int32(ord(FnLongjmp)):
    let isBack = fn.id == int32(ord(FnLongjmp))
    let f = if isBack: jumpBack(vm, own, pc) else: setJump(vm, own[0], pc, dest)
    if f.failed:
      discard stop(vm, pc, f)
      return Fail
    if not isBack: goOnAt vm, pc + 1
    return (if isBack: Entered else: GoOn)
  if fn.id == int32(ord(FnAbort)):
    let handled = handleAbort(vm, pc)
    if handled != GoOn: return handled
  var value = unset()
  var act = Go
  let refused = vm.m.faults.on and refuses(vm, fn.id, own, pc, value)
  let f = if refused: ok()
          elif vm.test.runs and not isHarmless(fn.id): testCall(vm, fn, own, value)
          elif waits(vm, fn.id): blockingCall(vm, fn, own, n - fn.skipped, pc, value, act)
          else: plainCall(vm, fn.id, own, n - fn.skipped, pc, value)
  if vm.m.faults.armed: vm.m.faults.armed = false
  if f.failed:
    discard stop(vm, pc, f)
    return Fail
  noteEvent pc
  if vm.frames.len > frames: return Entered   # pthread_once, `dest` can be the register of an argument that it needs again
  if act != Wait and dest >= 0'i32: r[int(dest)] = value
  if vm.frames.len > 0: goOnAt vm, pc + 1
  if vm.host.exited:
    noteFailedCheck vm
    Leave
  elif act == Wait or act == Pass and vm.threads.alive > 1 or vm.stopAt == 0'i64 and vm.fixed == 0: Switch
  else: GoOn

type InstrPtr = unchecked ptr Instr

proc after(i: InstrPtr; n: int): InstrPtr {.inline.} = cast[InstrPtr](cast[int](i) + n * sizeof(Instr))

template instrAt(n: int): InstrPtr {.untyped.} = after(cast[InstrPtr](code), n)

template pc(): int {.untyped.} =
  ## The number of the running instruction. The loop keeps the pointer `i` instead, an integer loop takes 4 % fewer
  ## machine instructions that way.
  (cast[int](i) - cast[int](code)) div sizeof(Instr)

template binaryOf(provOf, value: untyped) {.untyped.} =
  ## `provOf` is only computed when one of the numbers belongs to an allocation.
  let x {.inject.} = addr r[int(i.b)]
  let y {.inject.} = addr r[int(i.c)]
  if not (x.init and y.init): return uninit(vm, pc, "arithmetic")
  let a {.inject.} = x.bits
  let b {.inject.} = y.bits
  let keep = if (int32(x.prov) or int32(y.prov)) == 0'i32: NoAlloc else: provOf
  let d = addr r[int(i.a)]
  d.bits = value
  d.prov = keep
  d.init = true

template binary(value: untyped) {.untyped.} = binaryOf merged(x.prov, y.prov), value

template binaryImm(value: untyped) {.untyped.} =
  let x = addr r[int(i.b)]
  if not x.init: return uninit(vm, pc, "arithmetic")
  let a {.inject.} = x.bits
  let b {.inject.} = cast[uint64](i.imm)
  let keep = x.prov
  let d = addr r[int(i.a)]
  d.bits = value
  d.prov = keep
  d.init = true

template bitwise(value: untyped) {.untyped.} =
  if r[int(i.b)].init and r[int(i.c)].init: binary value
  elif not partlyCombined(i.op, i.k, r[int(i.b)], r[int(i.c)], r[int(i.a)]): return uninit(vm, pc, "arithmetic")

template bitwiseImm(value: untyped) {.untyped.} =
  if r[int(i.b)].init: binaryImm value
  elif not partlyCombined(i.op, i.k, r[int(i.b)], number(int(i.imm)), r[int(i.a)]):
    return uninit(vm, pc, "arithmetic")

# What rarely happens is in procs of its own that are not inlined. Their code would stand between that of the
# instructions, and the loop would not fit into the instruction cache.

proc badShift(vm: var Vm; pc, bits: int; by: uint64): Outcome {.noinline.} =
  stop(vm, pc, failure(BadShift, "shift of a " & $bits & " bit value by " & $cast[int64](by)))

proc badDivision(vm: var Vm; pc: int): Outcome {.noinline.} = stop(vm, pc, failure(DivByZero, "division by zero"))

proc badQuotient(vm: var Vm; pc: int): Outcome {.noinline.} =
  stop(vm, pc, failure(DivByZero, "division of the smallest integer by -1, the result does not fit"))

proc badIndex(vm: var Vm; pc: int; index, bound: int64): Outcome {.noinline.} =
  stop(vm, pc, failure(OutOfBounds, "index " & $index & " into an array of " & $bound & " elements"))

proc hugeIndex(vm: var Vm; pc: int; index, size: int64): Outcome {.noinline.} =
  stop(vm, pc, failure(OutOfBounds, "index " & $index & " for elements of " & $abs(size) &
                                    " bytes, that is beyond all addresses"))

proc badLength(vm: var Vm; pc: int; length: int64): Outcome {.noinline.} =
  stop(vm, pc, failure(OutOfBounds, "an array of variable length with " & $length & " bytes"))

proc noFunction(vm: var Vm; pc: int; id: int32): Outcome {.noinline.} =
  stop(vm, pc, failure(Unsupported, "C function " & vm.m.procs[int(id)].name))

proc noReturn(vm: var Vm; pc: int; message: int64): Outcome {.noinline.} =
  stop(vm, pc, failure(Unreachable, if message == 0'i64: "the end of a proc that must return a value"
                                    else: vm.m.messages[int(message) - 1]))

proc notSupported(vm: var Vm; pc: int; kind: ErrorKind; message: int64): Outcome {.noinline.} =
  stop(vm, pc, failure(kind, vm.m.messages[int(message)]))

proc arrayStep(vm: var Vm; i: Instr; r: Regs): bool {.noinline.} =
  ## The instructions for `--array-bounds`. False for the address of an array that was computed from an unset pointer.
  let v = r[int(i.b)]
  result = v.init or i.op == OpObject
  if not v.init: r[int(i.a)] = v
  elif i.op == OpObject: r[int(i.a)] = toScalar(asObject(vm.m.mem, toPointer(v), int(i.imm)))
  else:
    if wantsFree(vm.m.mem.parts): forgetIds vm.m.mem, allRoots(vm, true)
    let f = vm.m.arrays[int(i.c)]
    let start = toPointer(v) + int(i.imm) + -int(f.before)
    r[int(i.a)] = toScalar(arrayPart(vm.m.mem, start, int(f.size), int(f.rest), f.isLast, f.site) + int(f.before))

proc failedConversion(vm: var Vm; pc: int; problem: string): Outcome {.noinline.} =
  stop(vm, pc, failure(BadConversion, problem))

proc noRace(vm: var Vm; pc: int): Outcome {.noinline.} =
  ## The race that was found while variables were released.
  let found = vm.raced
  result = stop(vm, pc, found)

proc pause(vm: var Vm; pc, next: int): Outcome {.noinline.} =
  ## At the step `stopAt`. The frame goes on at `next`, but maybe another thread runs first, so its frame is on top.
  if vm.fixed == 0 and isStopped(vm):
    goOnAt vm, pc + 1
    return Stopped
  if vm.opts.maxSteps > 0'i64 and vm.steps >= vm.opts.maxSteps:
    return stop(vm, pc, failure(StepLimit, "stopped after " & plural(int(vm.steps), "step")))
  goOnAt vm, next
  if next == pc: dec vm.steps       # the call comes again
  passStop vm.threads, vm.steps, next == pc
  if vm.fixed > 0:
    setStop vm
    result = Done
  else:
    stopped vm.threads, vm.steps, next == pc
    result = schedule(vm)

template noShift() {.untyped.} =
  if b >= uint64(i.k) * 8'u64: return badShift(vm, pc, int(i.k) * 8, b)

template noZero() {.untyped.} =
  if b == 0'u64: return badDivision(vm, pc)

template noLowest() {.untyped.} =
  if b == high(uint64) and i.x != 0'i16 and s(a) == low(int64) shr (64'i64 - 8'i64 * int64(i.x)):
    return badQuotient(vm, pc)

template extension(value: untyped) {.untyped.} =
  let x = addr r[int(i.b)]
  let a {.inject.} = x.bits
  let keep = x.prov
  let known = x.init
  let d = addr r[int(i.a)]
  if known:
    d.bits = value
    d.prov = keep
    d.init = true
  else: d[] = partlyExtended(i.op, value, x[])

template setIf(cond: untyped) {.untyped.} =
  let x = addr r[int(i.b)]
  let y = addr r[int(i.c)]
  if not (x.init and y.init) and not isDecided(i.op, x[], y[]): return uninit(vm, pc, "a comparison")
  let a {.inject.} = x.bits
  let b {.inject.} = y.bits
  r[int(i.a)] = Scalar(bits: uint64(ord(cond)), prov: NoAlloc, init: true)

template jumpTo(target: int32) {.untyped.} =
  let to = instrAt(int(target))
  if cast[uint](to) <= cast[uint](i):
    inc vm.steps
    if vm.steps >= vm.stopAt: pauseAt int(target)
  i = to
  continue

template jumpIf(cond: untyped) {.untyped.} =
  let x = addr r[int(i.b)]
  let y = addr r[int(i.c)]
  if not (x.init and y.init) and not isDecided(i.op, x[], y[]): return uninit(vm, pc, "a comparison")
  let a {.inject.} = x.bits
  let b {.inject.} = y.bits
  if cond: jumpTo i.a

template jumpIfImm(cond: untyped) {.untyped.} =
  let x = addr r[int(i.b)]
  if not x.init and not isDecided(i.op, x[], number(int(i.imm))): return uninit(vm, pc, "a comparison")
  let a {.inject.} = x.bits
  let b {.inject.} = cast[uint64](i.imm)
  if cond: jumpTo i.a

template s(x: uint64): int64 = cast[int64](x)

template address(reg: int32; off: int64): Pointer {.untyped.} =
  let base = addr r[int(reg)]
  if not base.init: return uninitAddress(vm, pc)
  Pointer(address: base.bits + cast[uint64](off), prov: base.prov)

template stored(q: Pointer; v: Scalar): bool {.untyped.} =
  (i.k == 8'u8 and tryStore8(vm.m.mem, q, v)) or tryStore(vm.m.mem, q, int(i.k), int(i.x), v)

template loadWhole(q: Pointer; whenSet: untyped) {.untyped.} =
  ## Loads the value into the register. `whenSet` runs if all its bytes were initialised in memory.
  if not tryLoad(vm.m.mem, q, int(i.k), int(i.x), r[int(i.a)]):
    if loadFailure(vm, pc, q, int(i.k), int(i.x), r[int(i.a)]): return Failed
  if r[int(i.a)].init: whenSet
  else: partlyLoaded vm.m, q, int(i.k), r[int(i.a)]

proc extendSign(d: var Scalar; size: uint8) {.inline.} =
  ## Of a loaded value of 1, 2 or 4 bytes.
  let op = if size == 4'u8: OpSext32 elif size == 2'u8: OpSext16 else: OpSext8
  if not d.init: d = partlyExtended(op, d.bits, d)
  case op
  of OpSext32: d.bits = cast[uint64](int64(cast[int32](d.bits)))
  of OpSext16: d.bits = cast[uint64](int64(cast[int16](d.bits)))
  else: d.bits = cast[uint64](int64(cast[int8](d.bits)))

proc offsetOf(m: Machine; p: Pointer): int =
  var base, size = 0'u64
  bounds m.mem, p.prov, base, size
  result = int(p.address - base)

proc validLoad(m: Machine; v: var Scalar; size, valid: int; address: Pointer): Failure =
  ## The value must be one of the type. Negative values of an enum get their sign here.
  let values = addr m.valid[valid]
  if values.lo < 0'i64 and size < 8: extendSign v, uint8(size)
  if values[].contains(cast[int64](v.bits)): result = ok()
  else:
    let p = settled(m.mem, address)
    result = failure(InvalidValue, $size & "-byte read gives " & $cast[int64](v.bits) & ", which is not a value of " &
      values.name, p.prov, int32(offsetOf(m, p) and 0x7fffffff))

template check(f: Failure) {.untyped.} =
  let failed = f
  if failed.failed: return stop(vm, pc, failed)

template reload() {.untyped.} =
  ## Goes on with the frame on top.
  let top = vm.frames.len - 1
  p = vm.frames[top].p
  code = cast[Code](addr p.code[0])
  r = offset(vm.regs, vm.frames[top].base)
  i = instrAt(vm.frames[top].pc)

template switchThread() {.untyped.} =
  ## Goes on with the thread that the scheduler chooses. The top frame has the `pc` where this one goes on.
  let chosen = schedule(vm)
  if chosen != Done: return chosen
  break

template pauseAt(next: int) {.untyped.} =
  let paused = pause(vm, pc, next)
  if paused != Done: return paused
  break

template noRaced() {.untyped.} =
  if vm.raced.failed: return noRace(vm, pc)

template watched(p: Pointer; size: int; write: bool) {.untyped.} =
  if vm.watch: check noteAccess(vm, pc, p, size, write, false)

template finish(value: Scalar) {.untyped.} =
  ## Leaves the running proc.
  let res = value
  if vm.frames.len == 1 and vm.threads.current != owner:
    check checkLocks(vm, pc)
    noteThreadEnd vm
    noRaced
  if hasVars(p):
    leave vm, p, r, pc
    noRaced
  let dest = vm.frames[vm.frames.len-1].dest
  dec vm.frames.len
  if vm.frames.len == depth and vm.threads.current == owner:
    if depth == 0: vm.regs[0] = res
    return Done
  if vm.frames.len == 0:
    endOfThread vm, res
    switchThread
  reload
  if dest >= 0'i32: r[int(dest)] = res
  continue

template callProc(id: int32; count: int; kinds: int32) {.untyped.} =
  inc vm.steps
  if vm.steps >= vm.stopAt: pauseAt pc
  let q = procPtr(vm.m, id)
  let base = vm.frames[vm.frames.len-1].base + int(i.b)
  if q.kind == LengProc:
    if not q.ready:
      goOnAt vm, pc + 1
      let done = makeReady(vm, id, base + max(q.sig.params.len, count) + 1)
      if done != Done: return done
    check enter(vm, q, base, pc, i.c, count, kinds)
    if i.op == OpCall and not q.sig.varargs:
      i.imm = cast[int64](q)
      i.op = OpCallReady
    reload
    continue
  var value = unset()
  check heapCall(vm, q, offset(vm.regs, base), pc, value)
  noteEvent pc
  if i.c >= 0'i32: r[int(i.c)] = value

template callExternal(id: int32; count: int; kinds: int32) {.untyped.} =
  passes vm.m.args, kinds
  case runC(vm, id, r, int(i.b), count, pc, i.c)
  of GoOn: discard
  of Entered:
    reload
    continue
  of Switch: switchThread
  of Leave: return Exited
  of Fail: return Failed

template runIntrinsic(op: IntrinsicOp) {.untyped.} =
  if vm.ordered:
    if vm.watch and isAtomic(op) and atomicTurn(vm, pc, op, offset(r, int(i.b)), int(i.x)):
      goOnAt vm, pc
      switchThread
  elif vm.threads.alive > 1 and vm.fixed == 0:
    if op == CpuRelaxOp:
      vm.threads.lets = true
      goOnAt vm, pc + 1
      switchThread
    elif not vm.atomicNow and stopsBefore(vm):
      goOnAt vm, pc
      switchThread
    vm.atomicNow = false
    if vm.threads.plan.way != BySeed: countOperation vm
  var value = unset()
  if vm.watch and isAtomic(op): check atomicCall(vm, pc, op, offset(r, int(i.b)), int(i.imm), int(i.x), value)
  else: check callIntrinsic(vm.m, op, offset(r, int(i.b)), int(i.imm), int(i.x), value)
  noteEvent pc
  if i.c >= 0'i32: r[int(i.c)] = value

proc holds(op: Op; a, b: uint64): bool =
  case op
  of OpJTrue: a != 0'u64
  of OpJFalse: a == 0'u64
  of OpJEq, OpJEqI, OpSetEq: a == b
  of OpJNe, OpJNeI, OpSetNe: a != b
  of OpJLtS, OpJLtSI, OpSetLtS: cast[int64](a) < cast[int64](b)
  of OpJLeS, OpJLeSI, OpSetLeS: cast[int64](a) <= cast[int64](b)
  of OpJGtSI: cast[int64](a) > cast[int64](b)
  of OpJGeSI: cast[int64](a) >= cast[int64](b)
  of OpJLtU, OpJLtUI, OpSetLtU: a < b
  of OpJLeU, OpJLeUI, OpSetLeU: a <= b
  of OpJGtUI: a > b
  else: a >= b

const
  NoJump = -1'i32
  NoValue = -2'i32       ## something is not initialised

proc traced(vm: var Vm; p: ProcPtr; i: InstrPtr; r: Regs; pc: int): int32 {.noinline.} =
  ## Does and notes what `OpTraced` stands for. The result is the target of the jump, or one of the constants above.
  let op = Op(i.k)
  let b = vm.opts.batch
  if b == nil: return NoJump
  let t = b.trace
  let here = place(uint32(p.sym), pc)
  result = NoJump
  if op == OpNop:
    noteStrings vm, t, r[int(i.b)], r[int(i.c)]
    return
  let x = r[int(i.b)]
  if not x.init: return NoValue
  if op == OpSwitch:
    let at = x.bits - cast[uint64](i.imm)
    let n = vm.m.tables[int(i.c)].len
    if at < uint64(n): result = vm.m.tables[int(i.c)][int(at)]
    noteBranch t, here, int(result) + 2
    return
  let inReg = (op >= OpJEq and op <= OpJLeU) or not isJump(op)
  let y = if inReg: r[int(i.c)] else: number(int(i.imm))
  if not y.init: return NoValue
  let yes = holds(op, x.bits, y.bits)
  noteBranch t, here, ord(yes)
  if op notin {OpJTrue, OpJFalse} and int32(x.prov) == 0'i32 and int32(y.prov) == 0'i32:
    noteNumbers t, here, x.bits, y.bits
  if not isJump(op): r[int(i.a)] = number(ord(yes))
  elif yes: result = i.a

proc execFrame(vm: var Vm; depth, owner: int): Outcome =
  ## Runs the frame `depth` of the thread `owner` until it returns, beginning with the frame on top.
  ##
  ## Most instructions reach the last line, which goes on to the next one. A jump sets `i` itself and continues. After a
  ## call, a return or a switch of threads another frame is on top. Then the frame has the `pc` where it goes on, and
  ## `reload` takes `p`, `code`, `r` and `i` from it. A switch of threads ends the inner loop.
  let top = vm.frames.len - 1
  var p = vm.frames[top].p
  var code = cast[Code](addr p.code[0])
  var r = offset(vm.regs, vm.frames[top].base)
  var i = instrAt(vm.frames[top].pc)
  while true:
    while true:
      case i.op
      of OpNop: discard
      of OpConst: r[int(i.a)] = Scalar(bits: cast[uint64](i.imm), prov: NoAlloc, init: true)
      of OpAddrConst: r[int(i.a)] = toScalar(vm.m.consts[int(i.imm)])
      of OpThreadVar:
        let index = int(i.imm)
        if not hasThreadVar(vm, index):
          goOnAt vm, pc + 1
          let done = newThreadVar(vm, index)
          if done != Done: return done
        r[int(i.a)] = toScalar(vm.threads.list[vm.threads.current].tls[index])
      of OpUninit: r[int(i.a)] = Scalar(bits: 0'u64, prov: AllocId(int32(i.imm)), init: false)
      of OpMov: r[int(i.a)] = r[int(i.b)]
      of OpSext8: extension cast[uint64](int64(cast[int8](a)))
      of OpSext16: extension cast[uint64](int64(cast[int16](a)))
      of OpSext32: extension cast[uint64](int64(cast[int32](a)))
      of OpZext8: extension a and 0xff'u64
      of OpZext16: extension a and 0xffff'u64
      of OpZext32: extension a and 0xffffffff'u64
      of OpToBool: extension uint64(ord(a != 0'u64))
      of OpAdd: binary a + b
      of OpSub: binaryOf difference(x.prov, y.prov, a, b), a - b
      of OpMul: binary a * b
      of OpAnd: bitwise a and b
      of OpOr: bitwise a or b
      of OpXor: bitwise a xor b
      of OpShl:
        bitwise:
          noShift
          a shl b
      of OpShrS:
        bitwise:
          noShift
          cast[uint64](s(a) shr s(b))
      of OpShrU:
        bitwise:
          noShift
          a shr b
      of OpDivS:
        binary:
          noZero
          noLowest
          (if b == high(uint64): 0'u64 - a else: cast[uint64](s(a) div s(b)))   # wraps for the smallest integer
      of OpDivU:
        binary:
          noZero
          a div b
      of OpModS:
        binary:
          noZero
          noLowest
          (if b == high(uint64): 0'u64 else: cast[uint64](s(a) mod s(b)))
      of OpModU:
        binary:
          noZero
          a mod b
      of OpAddI: binaryImm a + b
      of OpSubI: binaryImm a - b
      of OpMulI: binaryImm a * b
      of OpAndI: bitwiseImm a and b
      of OpOrI: bitwiseImm a or b
      of OpXorI: bitwiseImm a xor b
      of OpShlI:
        bitwiseImm:
          noShift
          a shl b
      of OpShrSI:
        bitwiseImm:
          noShift
          cast[uint64](s(a) shr s(b))
      of OpShrUI:
        bitwiseImm:
          noShift
          a shr b
      of OpDivSI:
        binaryImm:
          noZero
          noLowest
          (if b == high(uint64): 0'u64 - a else: cast[uint64](s(a) div s(b)))   # wraps for the smallest integer
      of OpDivUI:
        binaryImm:
          noZero
          a div b
      of OpModSI:
        binaryImm:
          noZero
          noLowest
          (if b == high(uint64): 0'u64 else: cast[uint64](s(a) mod s(b)))
      of OpModUI:
        binaryImm:
          noZero
          a mod b
      of OpNot, OpNeg, OpNotBool:
        let x = r[int(i.b)]
        if x.init:
          var bits = 0'u64
          if i.op == OpNot: bits = not x.bits
          elif i.op == OpNeg: bits = 0'u64 - x.bits
          else: bits = uint64(ord(x.bits == 0'u64))
          r[int(i.a)] = Scalar(bits: bits, prov: (if i.op == OpNotBool: NoAlloc else: x.prov), init: true)
        elif i.op != OpNot or not partlyCombined(OpXorI, i.k, x, number(-1), r[int(i.a)]):
          return uninit(vm, pc, "arithmetic")
      of OpSetEq: setIf a == b
      of OpSetNe: setIf a != b
      of OpSetLtS: setIf s(a) < s(b)
      of OpSetLeS: setIf s(a) <= s(b)
      of OpSetLtU: setIf a < b
      of OpSetLeU: setIf a <= b
      of OpFloat:
        let x = r[int(i.b)]
        let y = r[int(i.c)]
        if not (x.init and y.init): return uninit(vm, pc, "arithmetic")
        r[int(i.a)] = floatOp(FloatOp(i.k), x, y, i.x)
      of OpFuse:
        let x = r[int(i.b)]
        let y = r[int(i.c)]
        let z = r[int(i.imm)]
        if not (x.init and y.init and z.init): return uninit(vm, pc, "arithmetic")
        r[int(i.a)] = fused(x, y, z, i.k, i.x)
      of OpFloatConv:
        let x = r[int(i.b)]
        if not x.init: return uninit(vm, pc, "a conversion")
        if FloatConv(i.k) == FloatToInt:
          let problem = conversionProblem(x, i.x, i.imm)
          if problem.len > 0: return failedConversion(vm, pc, problem)
        r[int(i.a)] = floatConv(FloatConv(i.k), x, i.x, i.imm)
      of OpJmp: jumpTo i.a
      of OpJmpOut:
        releaseSlots vm, r, i.b, i.c, userSite(vm.m, p, pc)
        noRaced
        jumpTo i.a
      of OpJTrue, OpJFalse:
        let x = addr r[int(i.b)]
        if not x.init: return uninit(vm, pc, "a condition")
        if (x.bits != 0'u64) == (i.op == OpJTrue): jumpTo i.a
      of OpJEq: jumpIf a == b
      of OpJNe: jumpIf a != b
      of OpJLtS: jumpIf s(a) < s(b)
      of OpJLeS: jumpIf s(a) <= s(b)
      of OpJLtU: jumpIf a < b
      of OpJLeU: jumpIf a <= b
      of OpJEqI: jumpIfImm a == b
      of OpJNeI: jumpIfImm a != b
      of OpJLtSI: jumpIfImm s(a) < s(b)
      of OpJLeSI: jumpIfImm s(a) <= s(b)
      of OpJGtSI: jumpIfImm s(a) > s(b)
      of OpJGeSI: jumpIfImm s(a) >= s(b)
      of OpJLtUI: jumpIfImm a < b
      of OpJLeUI: jumpIfImm a <= b
      of OpJGtUI: jumpIfImm a > b
      of OpJGeUI: jumpIfImm a >= b
      of OpSwitch:
        let x = addr r[int(i.b)]
        if not x.init: return uninit(vm, pc, "a case selector")
        let at = x.bits - cast[uint64](i.imm)
        if at < uint64(vm.m.tables[int(i.c)].len): jumpTo vm.m.tables[int(i.c)][int(at)]
      of OpLoad8:
        let q = address(i.b, i.imm)
        if not tryLoad8(vm.m.mem, q, r[int(i.a)]):
          if loadFailure(vm, pc, q, 8, 8, r[int(i.a)]): return Failed
          if not r[int(i.a)].init: partlyLoaded vm.m, q, 8, r[int(i.a)]
        watched q, 8, false
      of OpLoadU:
        let q = address(i.b, i.imm)
        loadWhole q: discard
        watched q, int(i.k), false
      of OpLoadS:
        let q = address(i.b, i.imm)
        loadWhole q: discard
        extendSign r[int(i.a)], i.k
        watched q, int(i.k), false
      of OpLoadValid:
        let q = address(i.b, i.imm)
        loadWhole q:
          if r[int(i.a)].bits >= uint64(i.c shr 16'i32):
            check validLoad(vm.m, r[int(i.a)], int(i.k), int(i.c and 0xffff'i32), q)
        watched q, int(i.k), false
      of OpStore:
        let q = address(i.a, i.imm)
        if r[int(i.b)].init:
          if not stored(q, r[int(i.b)]):
            if storeFailure(vm, pc, q, int(i.k), int(i.x), r[int(i.b)]): return Failed
        else:
          check partlyStored(vm.m, q, int(i.k), int(i.x), r[int(i.b)])
          noteEvent pc
        watched q, int(i.k), true
      of OpLoadBits:
        let q = address(i.b, i.imm)
        var value = unset()
        check loadBits(vm.m, q, int(i.k), int(i.x), i.c, value)
        r[int(i.a)] = value
        watched bitBytes(q, i[]), bitByteCount(i[]), false
      of OpStoreBits:
        let q = address(i.a, i.imm)
        check storeBits(vm.m, q, int(i.k), int(i.x), i.c, r[int(i.b)])
        noteEvent pc
        watched bitBytes(q, i[]), bitByteCount(i[]), true
      of OpStoreI:
        let q = address(i.a, i.imm)
        let v = number(int(i.b))
        if not stored(q, v):
          if storeFailure(vm, pc, q, int(i.k), int(i.x), v): return Failed
        watched q, int(i.k), true
      of OpLea:
        let q = address(i.b, i.imm)
        r[int(i.a)] = toScalar(q)
      of OpIndex:
        let y = addr r[int(i.c)]
        if not y.init: return uninit(vm, pc, "an index")
        var distance = 0'i64
        {.keepOverflowFlag.}:
          distance = s(y.bits) * i.imm
          if overflowFlag(): return hugeIndex(vm, pc, s(y.bits), i.imm)
        let q = address(i.b, distance)
        r[int(i.a)] = toScalar(q)
      of OpBound:
        let y = addr r[int(i.b)]
        if not y.init: return uninit(vm, pc, "an index")
        if y.bits > cast[uint64](i.imm) or (i.k == 0'u8 and y.bits == cast[uint64](i.imm)):
          return badIndex(vm, pc, s(y.bits), i.imm)
      of OpAlloc:
        if r[int(i.a)].prov != NoAlloc:
          releaseSlots vm, r, i.a, i.a + 1'i32, userSite(vm.m, p, pc)
          noRaced
        r[int(i.a)] = newVariable(vm, int(i.imm))
      of OpAllocBytes:
        let n = r[int(i.b)]
        if not n.init: return uninit(vm, pc, "the length of an array")
        if s(n.bits) <= 0'i64 or n.bits > 0x7fffffff'u64:
          return badLength(vm, pc, s(n.bits))
        if r[int(i.a)].prov != NoAlloc:
          releaseSlots vm, r, i.a, i.a + 1'i32, userSite(vm.m, p, pc)
          noRaced
        let info = addr vm.m.vars[int(i.imm)]
        r[int(i.a)] = toScalar(allocateVariable(vm.m.mem, int(n.bits), int(info.align), StackVar, info.site))
      of OpTrack:
        let q = toPointer(r[int(i.a)])
        track vm.m.mem, q
        if i.k == 1'u8: vm.m.mem.event = copiedEvent(q.prov, nilPointer())
        noteEvent pc
      of OpLend:
        let v = r[int(i.a)]
        if v.init:
          if wantsFree(vm.m.mem.loans): forgetIds vm.m.mem, allRoots(vm, true)
          let q = lend(vm.m.mem, toPointer(v), int(i.imm), LoanKind(i.k), Site(i.c))
          if q.prov != v.prov:
            r[int(i.a)] = toScalar(q)
            r[int(i.b)] = toScalar(q)
      of OpArray, OpObject:
        if not arrayStep(vm, i[], r): return uninitAddress(vm, pc)
      of OpTemp:
        if r[int(i.a)].prov == NoAlloc: r[int(i.a)] = newVariable(vm, int(i.imm))
      of OpRelease:
        releaseSlots vm, r, i.b, i.c, userSite(vm.m, p, pc)
        noRaced
      of OpLenStored:
        let q = address(i.a, i.imm)
        if i.k == 0'u8: seqLenChanged vm.m.mem, q, int(i.c)
        else: stringLenChanged vm.m.mem, q, int(i.c), int(i.x)
      of OpChunkSize:
        let q = address(i.b, 0'i64)
        var n = 0
        check blockSize(vm.m.mem, q, n)
        r[int(i.a)] = number(if n <= int(i.c): n else: n + int(i.imm))
      of OpCopy:
        let q = address(i.a, 0'i64)
        let src = address(i.b, 0'i64)
        if i.imm > 0'i64: check copyBytes(vm.m.mem, q, src, int(i.imm), int(i.x), int(i.k))
        noteEvent pc
        watched src, int(i.imm), false
        watched q, int(i.imm), true
      of OpZero:
        let q = address(i.a, 0'i64)
        if i.imm > 0'i64: check fillBytes(vm.m.mem, q, int(i.imm), 0'u8)
        noteEvent pc
        watched q, int(i.imm), true
      of OpOvf:
        let x = r[int(i.b)]
        let y = r[int(i.c)]
        if not (x.init and y.init): return uninit(vm, pc, "arithmetic")
        var overflow = false
        let keep = if OvfOp(i.k) == OvfSub: difference(x.prov, y.prov, x.bits, y.bits) else: merged(x.prov, y.prov)
        r[int(i.a)] = Scalar(bits: checkedOp(OvfOp(i.k), x.bits, y.bits, int(i.x), overflow), prov: keep, init: true)
        r[int(i.imm)] = number(ord(overflow))
      of OpCall: callProc i.a, int(i.imm), int32(i.x)
      of OpCallReady:
        inc vm.steps
        if vm.steps >= vm.stopAt: pauseAt pc
        let q = cast[ProcPtr](i.imm)
        let base = vm.frames[vm.frames.len-1].base + int(i.b)
        if hasAggregates(q) or not hasRoom(vm, q, base):
          check enter(vm, q, base, pc, i.c)
        else: addFrame vm, q, offset(r, int(i.b)), base, pc, i.c
        r = offset(r, int(i.b))
        p = q
        code = cast[Code](addr q.code[0])
        i = instrAt(0)
        continue
      of OpCallPtr:
        var id = lastTarget(vm, r[int(i.a)], int(i.imm))
        if id < 0'i32:
          check procBehind(vm, r[int(i.a)], vm.m.sigs[int(i.imm)], id)
          vm.m.sigs[int(i.imm)].accepted = id + 1'i32
        let target = procPtr(vm.m, id)
        let given = vm.m.sigs[int(i.imm)].params.len
        if given < target.sig.params.len: r[int(i.b) + given] = unset()     # see `hasEnv`
        if target.kind in {LengProc, HeapProc}: callProc id, int(i.x), vm.m.sigs[int(i.imm)].kinds
        elif target.fn < 0'i32: return noFunction(vm, pc, id)
        else: callExternal target.fn, int(i.x), vm.m.sigs[int(i.imm)].kinds
      of OpExtern: callExternal i.a, int(i.imm), int32(i.x)
      of OpLock:
        if vm.ordered and lockTurn(vm, LockEvent(int(i.imm)), r[int(i.b)]):
          goOnAt vm, pc
          switchThread
        check lockCall(vm, pc, LockEvent(int(i.imm)), r[int(i.b)], r[int(i.a)])
      of OpIntrinsic: runIntrinsic IntrinsicOp(i.a)
      of OpCount:
        countRefs vm, CountOp(int(i.imm)), (if i.b >= 0'i32: r[int(i.b)] else: unset()), pc
      of OpTestHooks:
        goOnAt vm, pc + 1
        let tested = testHooks(vm, int(i.imm), r[0])
        if tested != Done: return tested
      of OpSeen: vm.m.seen[int(i.imm)].ran = true
      of OpTestLaws:
        goOnAt vm, pc + 1
        let tested = testLaws(vm, int(i.imm))
        if tested != Done: return tested
      of OpCompared:
        goOnAt vm, pc + 1
        compareResults vm
      of OpBroken:
        goOnAt vm, pc + 1
        return stop(vm, pc, failure(BrokenContract, ""))
      of OpRet:
        finish((if i.b >= 0'i32: r[int(i.b)] else: unset()))
      of OpRetAgg:
        let q = address(i.c, 0'i64)
        let src = address(i.b, 0'i64)
        if i.imm > 0'i64: check copyBytes(vm.m.mem, q, src, int(i.imm), 1, int(i.k))
        noteEvent pc
        watched src, int(i.imm), false
        watched q, int(i.imm), true
        finish unset()
      of OpNoReturn: return noReturn(vm, pc, i.imm)
      of OpStop: finish unset()
      of OpTraced:
        let to = traced(vm, p, i, r, pc)
        if to == NoValue:
          return uninit(vm, pc, (case Op(i.k)
                                 of OpSwitch: "a case selector"
                                 of OpJTrue, OpJFalse: "a condition"
                                 else: "a comparison"))
        if to != NoJump: jumpTo to
      of OpUnsupported: return notSupported(vm, pc, (if i.a == 0'i32: Unsupported else: BadCall), i.imm)
      i = after(i, 1)
    # Another thread may run now. One that had to wait does its call again.
    reload
    if vm.threads.list[vm.threads.current].retry:
      vm.threads.list[vm.threads.current].retry = false
      i = after(i, -1)

proc fillsOwnRoom(vm: var Vm): bool {.noinline.} =
  ## The last failure is a write of the library into the room of a string behind its length. `ensureUniqueLong` copies
  ## all the old characters when a shared string becomes shorter. The whole block can be used then until the next
  ## length is stored, and the instruction runs again.
  result = false
  let f = vm.failure
  if f.kind != OutOfBounds or not f.msg.endsWith(UnusedRoom) or vm.frames.len == 0: return
  var k = vm.frames.len - 1
  while k >= 0 and not result:
    let file = posOf(vm.m.prog, vm.frames[k].p.decl).file
    if file.endsWith("/std/system/stringimpl.nim"): result = true
    elif not file.endsWith("/std/system/memory.nim"): return
    dec k
  if not result: return
  unlimit vm.m.mem, f.alloc
  vm.failure = ok()
  goOnAt vm, vm.frames[vm.frames.len-1].pc - 1

proc exec(vm: var Vm): Outcome =
  ## Runs the frame on top until it returns.
  let depth = vm.frames.len - 1
  let owner = if vm.parked < 0: vm.threads.current else: -1
  result = execFrame(vm, depth, owner)
  while result == Failed and fillsOwnRoom(vm): result = execFrame(vm, depth, owner)

proc addInlined(m: Machine; p: ProcPtr; at: int; stack: var seq[Place]) =
  ## The calls in the program that were replaced by the code around this position. The name of the proc goes to the
  ## last one, because the code does not tell the names of the others.
  for i in inlinedAt(p, at):
    let pos = posOf(m.prog, p.inlinedCalls[i].call)
    let last = stack.len - 1
    if not isLibrary(pos) and pos.file.len > 0 and (pos.line != stack[last].pos.line or pos.file != stack[last].pos.file):
      stack[last].procName = ""
      stack.add Place(pos: pos, inlinedFrom: noPos(), procName: p.name)

proc callStack(m: Machine; frames: Frames; omitted: var int): seq[Place] =
  result = @[]
  var i = frames.len - 1
  while i >= 0 and result.len < 50:
    let p = frames[i].p
    if isNimStart(m, p) and result.len > 0: return
    if m.contracts.on and result.len > 0 and isTester(m.contracts, m.prog.pool.symString(p.sym)):
      dec i      # its place is that of the proc that it tests
      continue
    let at = positionIndex(m, p, callPc(frames[i]))
    var site = Place(pos: p.positions[at].userPos, inlinedFrom: noPos(), procName: p.name)
    if isLibrary(p.positions[at].pos) and not p.spots[at].userInLib: site.inlinedFrom = p.positions[at].pos
    result.add site
    addInlined m, p, at, result
    dec i
  omitted = i + 1

proc threadPlace(vm: Vm; thread: int; isBefore: bool): SrcPos =
  ## Where a thread is in the program. `isBefore`: its next instruction counts, not the last one.
  var frames = if thread == vm.threads.current: vm.frames else: vm.stacks[thread].frames
  if frames.len == 0: return noPos()
  if isBefore: inc frames[frames.len-1].pc
  var omitted = 0
  let stack = callStack(vm.m, frames, omitted)
  if isBefore: dec frames[frames.len-1].pc
  result = placeInProgram(stack)

proc addCircle(vm: Vm; r: var Report) =
  ## What each thread did with the locks of a circle.
  for q in vm.threads.circle:
    let who = threadName(q.thread)
    r.steps.add Step(text: who & " took " & title(vm.m.mem, q.held.lock.prov), pos: sitePos(vm.m.mem, q.held.site))
    r.steps.add Step(text: "and then asked for " & title(vm.m.mem, q.wanted.lock.prov),
                     pos: sitePos(vm.m.mem, q.wanted.site))

proc addHeld(vm: Vm; r: var Report; thread: int; held: HeldLock) =
  r.steps.add Step(text: threadName(thread) & " took " & title(vm.m.mem, held.lock.prov),
                   pos: sitePos(vm.m.mem, held.site))

proc addAbandoned(vm: Vm; r: var Report) =
  ## A deadlock may wait for one of these locks.
  for a in vm.abandoned:
    if isAbandoned(vm, a):
      r.steps.add Step(text: threadName(a.thread) & " ended without releasing " &
                             title(vm.m.mem, a.held.lock.prov) & ", taken", pos: sitePos(vm.m.mem, a.held.site))

proc addThreads(vm: Vm; r: var Report) =
  ## Where each thread is, the main thread first.
  for i in 0 ..< vm.threads.list.len:
    if not isEnded(vm.threads, i):
      let does = if isWaiting(vm.threads, i): " waits for " & reason(vm.threads, i) else: " runs"
      var s = ThreadStack(title: threadName(i) & does, stack: @[], omitted: 0)
      s.stack = callStack(vm.m, (if i == vm.threads.current: vm.frames else: vm.stacks[i].frames), s.omitted)
      r.threads.add s

proc references(file: string; rc: uint64): int =
  ## The count starts at 0 for one reference. In `orc` and `yrc` the lowest 4 bits are flags.
  let shift = if file.endsWith("/orc.nim") or file.endsWith("/yrc.nim"): 4'i64 else: 0'i64
  int(cast[int64](rc) shr shift) + 1

proc countsReferences(file: string): bool =
  libraryPart(file) >= 0 and (file.endsWith("arc.nim") or file.endsWith("/orc.nim") or file.endsWith("/yrc.nim") or
    file.endsWith("/ownedrefs.nim"))

proc eventText(m: Machine; p: ProcPtr; pc: int; e: BlockEvent): string =
  ## "" for a store that is no change of the reference count.
  case e.kind
  of NoEvent, Written, Copied: result = ""
  of Allocated: result = "allocated"
  of Freed: result = "freed"
  of Made, FirstRead, Filled, Intruded: result = ""
  of Stored:
    result = ""
    let file = p.positions[positionIndex(m, p, pc)].pos.file
    if countsReferences(file):
      let old = references(file, e.old)
      let now = references(file, e.now)
      if old != now: result = "references " & $old & " -> " & $now

proc callsOutside(vm: Vm; pc: int; users: var seq[SrcPos]): seq[SrcPos] =
  ## Where the innermost three procs are that do not belong to the counting or to the allocator, also inlined ones.
  ## `users` are their places in the program.
  result = @[]
  template take(pos, inProgram: SrcPos) {.untyped.} =
    let at = pos
    if result.len > 0 or not (countsReferences(at.file) or at.file.endsWith("/std/system/memory.nim") or
        at.file.endsWith("/std/system/mimalloc.nim")):
      result.add at
      users.add inProgram
  for i in countdown(vm.frames.len - 1, 0):
    let p = vm.frames[i].p
    let at = positionIndex(vm.m, p, frameLine(vm, i, pc))
    take p.positions[at].pos, p.positions[at].userPos
    for k in inlinedAt(p, at):
      if result.len >= 3: return
      take posOf(vm.m.prog, p.inlinedCalls[k].place), posOf(vm.m.prog, p.inlinedCalls[k].call)
    if result.len >= 3: return

proc add(calls: var ManualCalls; place: string) =
  var i = calls.places.find(place)
  if i < 0:
    i = calls.places.len
    calls.places.add place
    calls.counts.add 0
  inc calls.counts[i]
  inc calls.count

proc noteManual(vm: var Vm; pc: int; name: string): bool =
  ## Counts the call if the change of the count comes from this proc of refops.nim. False if that is not certain: the
  ## compiler gives hooks of its own a position in this file too, and such a hook may release the object behind another.
  const File = "/std/system/refops.nim"
  var users: seq[SrcPos] = @[]
  let at = callsOutside(vm, pc, users)
  if at.len < 3 or not at[1].file.endsWith(File): return true
  # The scope of an inlined `GC_ref` may be missing. No hook that adds a reference is called by another one.
  let user = if name == "GC_ref" and not isLibrary(users[1]): users[1] else: users[2]
  var line = ""
  if at[2].file.endsWith(File) or not sourceLine(user, line) or not line.contains(name): return false
  if name == "GC_ref": add vm.refCalls, show(user)
  else: add vm.unrefCalls, show(user)
  result = true

proc noteCount(vm: var Vm; pc: int; e: BlockEvent) =
  ## For the history of a block, which knows the calls of `GC_ref` and `GC_unref` at the end.
  var change = -1
  if e.kind == Stored:
    let file = vm.frames[vm.frames.len-1].p.positions[positionIndex(vm.m, vm.frames[vm.frames.len-1].p, pc)].pos.file
    change = references(file, e.now) - references(file, e.old)
    vm.releasedLast = references(file, e.now) == 0
  elif e.kind != Freed or vm.releasedLast: return
  let clear = if change == 1: noteManual(vm, pc, "GC_ref")
              elif change == -1: noteManual(vm, pc, "GC_unref")
              else: false
  if not clear: vm.unclearCalls = true

proc addPlaces(m: Machine; p: ProcPtr; pc: int; places: var seq[Place]) =
  ## Where an instruction is, then the calls that were inlined around it. Only the last place has the name of the proc.
  let at = positionIndex(m, p, pc)
  places.add Place(pos: p.positions[at].userPos, inlinedFrom: noPos(), procName: "")
  for i in inlinedAt(p, at):
    let pos = posOf(m.prog, p.inlinedCalls[i].call)
    let last = places[places.len - 1].pos
    if pos.line != last.line or pos.file != last.file:
      places.add Place(pos: pos, inlinedFrom: noPos(), procName: "")
  places[places.len - 1].procName = p.name

proc libraryHook(m: Machine; pos: SrcPos): Hook =
  if isLibrary(pos): hookAt(m.hooks, pos) else: NoHook

proc hookAround(vm: var Vm; pc: int): Hook =
  ## The innermost hook of the standard library that the instruction belongs to.
  for i in countdown(vm.frames.len - 1, 0):
    let p = vm.frames[i].p
    let at = positionIndex(vm.m, p, frameLine(vm, i, pc))
    result = libraryHook(vm.m, p.positions[at].pos)
    for k in inlinedAt(p, at):
      if result != NoHook: return
      result = libraryHook(vm.m, posOf(vm.m.prog, p.inlinedCalls[k].place))
    if result != NoHook or not p.spots[at].userInLib: return
  result = NoHook

proc userFrame(vm: Vm; pc: int): int =
  ## The innermost frame that runs code of the program, 0 if there is none.
  result = vm.frames.len - 1
  while result > 0:
    let p = vm.frames[result].p
    if not p.spots[positionIndex(vm.m, p, frameLine(vm, result, pc))].userInLib and not p.name.startsWith("="):
      return
    dec result

proc isManualCount(vm: var Vm; pc, user: int; site: int32): bool =
  ## The change of a count comes from `GC_ref` or `GC_unref`. An inlined call may have lost its position in refops.nim,
  ## so the line of the program is read too, once.
  const File = "/std/system/refops.nim"
  for i in countdown(vm.frames.len - 2, user):
    let p = vm.frames[i].p
    let at = positionIndex(vm.m, p, frameLine(vm, i, pc))
    if p.positions[at].pos.file.endsWith(File): return true
    for k in inlinedAt(p, at):
      if posOf(vm.m.prog, p.inlinedCalls[k].place).file.endsWith(File): return true
  if not knowsLine(vm.refCosts, site):
    let p = vm.frames[user].p
    var line = ""
    let found = sourceLine(p.positions[positionIndex(vm.m, p, frameLine(vm, user, pc))].userPos, line)
    noteLine vm.refCosts, site, found and (line.contains("GC_ref") or line.contains("GC_unref"))
  result = isManualLine(vm.refCosts, site)

proc ownerIndex(vm: var Vm; p: ProcPtr): int32 =
  ownerOf(vm.refCosts, cast[int](p), (if p.name == ModuleInit: "" else: p.name), posOf(vm.m.prog, p.decl))

proc valueIn(vm: var Vm; p: ProcPtr; pc: int; reg: int32): int32 =
  ## The instruction of `p` that put into a register what `reg` holds in front of the instruction `pc`, found through
  ## moves. A parameter of `p` is `FirstParam` minus its number.
  let who = ownerIndex(vm, p)
  result = valueAt(vm.refCosts, who, pc, reg)
  if result != NotAsked: return
  result = UnknownValue
  var r = reg
  var at = pc
  for _ in 1 .. 50:
    let d = definition(vm.m, p, at, r)
    if d == Unclear: break
    if d == AtStart:
      if int(r) < p.sig.params.len: result = FirstParam - r
      break
    let i = p.code[d]
    if i.op notin Moves and i.op != OpObject and (i.op != OpLea or i.imm != 0'i64):
      result = int32(d)
      break
    r = i.b
    at = d
  keepValue vm.refCosts, who, pc, reg, result

proc copyValue(vm: var Vm; frame: var int): int32 =
  ## The `=dup` of a `ref` returns its parameter with one more count. So an increment in this proc also counts the
  ## result of the call, a value of the caller at `frame`.
  result = UnknownValue
  frame = vm.frames.len - 2
  let p = vm.frames[frame].p
  let at = callPc(vm.frames[frame])
  if frame == 0 or not p.name.startsWith("=dup") or valueIn(vm, p, at, p.code[at].b) != FirstParam: return
  let caller = vm.frames[frame - 1]
  let call = caller.p.code[callPc(caller)]
  if call.op in {OpCall, OpCallReady} and call.c >= 0'i32 and caller.base + int(call.b) == vm.frames[frame].base:
    dec frame
    result = int32(callPc(caller))

proc countedValue(vm: var Vm; user: int; frame: var int; param: var int32): int32 =
  ## The value whose count the proc on top changes, and the frame of the proc that made it. A parameter is followed
  ## into the caller. `param` is set if it is one of the proc at `user`.
  const Depth = 8
  frame = vm.frames.len - 2
  var at = callPc(vm.frames[frame])
  var r = vm.frames[frame].p.code[at].b
  result = UnknownValue
  for hop in 1 .. Depth:
    result = valueIn(vm, vm.frames[frame].p, at, r)
    if result > FirstParam or frame == 0 or hop == Depth: return
    let index = FirstParam - result
    let caller = vm.frames[frame - 1]
    let call = caller.p.code[callPc(caller)]
    if call.op notin {OpCall, OpCallReady, OpCallPtr} or caller.base + int(call.b) != vm.frames[frame].base: return
    if frame == user: param = paramId(vm.refCosts, ownerIndex(vm, vm.frames[frame].p), index)
    dec frame
    at = callPc(caller)
    r = call.b + index

proc calledNim2(vm: Vm; p: ProcPtr; start: NifLineInfo): Called =
  ## The place of the symbol is in the generated C file. The one of the body is that of the proc in the source, also for
  ## an instance of a generic proc. The compiler makes hooks with the place of a type or variable.
  let isTop = p.name == "NimMainModule"
  let place = if isTop and start.isValid: SrcPos(file: fileName(vm.m.prog, start.file), line: start.line, col: 1'i32)
              else: definedAt(vm.m.prog, p.sym)
  let name = nimName(p.name)
  var source = ""
  let isWritten = not name.startsWith("=") or sourceLine(place, source) and source.contains(name)
  result = Called(name: (if isTop: "" else: name), pos: place, isOwn: start.isValid and isOwn(place.file) and isWritten,
                  steps: 0)

proc calledProc(vm: Vm; p: ProcPtr): Called =
  ## An instance of a generic proc has the place of its first call, so the first statement tells the file.
  var n = if vm.m.prog.cBodies.len > 0: cBody(vm.m.prog, p.sym) else: default(Cursor)
  let isC = not cursorIsNil(n)
  if not isC: n = p.decl
  let body = takeProcDecl(n).body
  let start = startOfBody(vm.m, body)
  if isC and (p.name == "NimMainModule" or nimName(p.name).len > 0): return calledNim2(vm, p, start)
  var place = posOf(vm.m.prog, p.decl)
  if start.isValid:
    let first = SrcPos(file: fileName(vm.m.prog, start.file), line: start.line, col: 1'i32)
    if place.file != first.file or place.line > first.line: place = first
  # `main` and other C functions that the compiler of Nim 2 adds seem to be in the file of the last line before them.
  let inLibrary = isC and place.file.endsWith(".nim") or
    not cursorIsNil(body) and rawLineInfo(body).isValid and isLibFile(vm.m, rawLineInfo(body).file)
  result = Called(name: (if p.name == ModuleInit: "" else: p.name), pos: place,
                  isOwn: start.isValid and not inLibrary and isOwn(place.file) and isWritten(vm.m, p.decl, p.name),
                  steps: 0)

proc noteGrowth(vm: var Vm; op: CountOp) =
  ## For `--growth`: the proc that runs now begins or ends.
  if vm.fixed > 0: return
  let me = vm.threads.current
  let depth = vm.frames.len - 1
  let steps = threadSteps(vm.threads, vm.steps)
  if op == ProcEnds:
    var isLargest = false
    let id = ends(vm.growth, me, depth, steps, isLargest)
    if isLargest and depth > 0:
      var i = depth - 1
      while i > 0 and vm.frames[i].p.spots[positionIndex(vm.m, vm.frames[i].p, callPc(vm.frames[i]))].userInLib: dec i
      setPlace vm.growth, id, sitePos(vm.m.mem, userSite(vm.m, vm.frames[i].p, callPc(vm.frames[i])))
    return
  let p = vm.frames[depth].p
  var id = idOf(vm.growth, cast[int](p))
  if id < 0'i32: id = addProc(vm.growth, cast[int](p), calledProc(vm, p))
  begins vm.growth, me, depth, id, steps

proc noteCall(vm: var Vm; op: CountOp) =
  ## For `--budget`: the proc that runs now begins or ends.
  let me = vm.threads.current
  let depth = vm.frames.len - 1
  let steps = threadSteps(vm.threads, vm.steps)
  if op == ProcEnds:
    ends vm.calls, me, depth, steps
    return
  let p = vm.frames[depth].p
  var id = idOf(vm.calls, cast[int](p))
  if id < 0'i32: id = addProc(vm.calls, cast[int](p), calledProc(vm, p))
  begins vm.calls, me, depth, id, steps

proc countRefs(vm: var Vm; op: CountOp; address: Scalar; pc: int) {.noinline.} =
  ## For `--costs`: a call begins, or the proc that runs now changes the count of the object at `address`. The change
  ## belongs to the innermost proc of the program and to its line.
  if op in {ProcBegins, ProcEnds}:
    if vm.growth.on: noteGrowth vm, op else: noteCall vm, op
    return
  let me = vm.threads.current
  if op == CallBegins:
    entered vm.refCosts, me, vm.frames.len - 1
    return
  if op == CountUnknown:
    vm.refCosts.unknown = true
    return
  var before = 0'i64
  let number = if address.init: refCount(vm.m.mem, settled(vm.m.mem, toPointer(address)), before) else: 0
  if number == 0 or (op == CountDownOwned and before != 0'i64): return     # `arcDec` follows if others refer to it
  let user = userFrame(vm, pc)
  let p = vm.frames[user].p
  let site = int32(userSite(vm.m, p, frameLine(vm, user, pc)))
  let who = ownerIndex(vm, p)
  var value = UnknownValue
  var frame = user
  var param = -1'i32
  var copyFrame = user
  var copy = UnknownValue
  if vm.frames.len >= 2 and not isManualCount(vm, pc, user, site):
    value = countedValue(vm, user, frame, param)
    if op == CountUp: copy = copyValue(vm, copyFrame)
  let call = callAt(vm.refCosts, me, frame)
  if op == CountUp:
    incremented vm.refCosts, int32(number), site, who, before, param,
      [Counted(call: call, value: value), Counted(call: callAt(vm.refCosts, me, copyFrame), value: copy)]
  else: decremented vm.refCosts, int32(number), site, who, before, Counted(call: call, value: value)

proc refLines(vm: Vm): seq[(SrcPos, RefCounts)] =
  result = @[]
  for i in 0 ..< vm.refCosts.sites.len:
    let counts = vm.refCosts.sites[i]
    if counts.incs > 0 or counts.decs > 0: result.add (sitePos(vm.m.mem, Site(i)), counts)

proc refParams(vm: Vm): seq[ParamRow] =
  ## The parameters that cancelled increments came through.
  result = @[]
  for one in vm.refCosts.params:
    if one.cancels > 0:
      let p = cast[ProcPtr](vm.refCosts.ownerKeys[int(one.owner)])
      result.add ParamRow(name: paramName(vm.m, p.decl, int(one.index)),
                          owner: vm.refCosts.ownerNames[int(one.owner)], cancels: one.cancels)

proc countEvent(vm: var Vm; pc: int; e: BlockEvent) =
  ## For `--costs`. To count references and to release a block is no use of its contents.
  let p = vm.frames[vm.frames.len-1].p
  let hook = hookAround(vm, pc)
  if e.kind == Made:
    # The hooks that the compiler makes have the position of the type. Their caller is the place that copies.
    let frame = userFrame(vm, pc)
    if frame < vm.frames.len - 1 and vm.frames[frame + 1].p.name.startsWith("="):
      chargeTo vm.m.mem, e.id, userSite(vm.m, vm.frames[frame].p, frameLine(vm, frame, pc))
    if hook == CopyHook: countContents vm.m.mem, e.id
  elif hook == DestroyHook or countsReferences(p.positions[positionIndex(vm.m, p, pc)].pos.file): hide vm.m.mem, e.id

proc placeText(vm: Vm; address: Pointer): string =
  ## As in `--track:PLACE`, "" if it has no name there.
  let p = settled(vm.m.mem, address)
  let number = ownNumber(vm.m.mem, p.prov)
  let offset = $offsetOf(vm.m, p)
  if number > 0: return $number & "+" & offset
  result = ""
  if p.prov == NoAlloc: return
  let site = siteOf(vm.m.mem, p.prov)
  let name = siteName(vm.m.mem, site)
  let pos = sitePos(vm.m.mem, site)
  if name.len > 0 and name != "temporary" and name.find('`') < 0 and pos.file.len > 0 and not isLibrary(pos):
    result = name & (if offset != "0": "+" & offset else: "")

proc registers(vm: Vm; depth, now: int; lost: int32): Registers =
  let f = vm.frames[depth]
  Registers(p: f.p, r: offset(vm.regs, f.base), now: now, lost: lost)

proc isSame(v, loaded: Scalar; size: int): bool =
  let shift = uint64(64 - 8 * size)
  loaded.init and (v.bits shl shift) == (loaded.bits shl shift)

proc sourceOf(vm: Vm; pc: int; reg: int32; isAddress: bool): Pointer =
  ## The place in memory that the value of a register was read from, through moves and calls. The nil pointer if that is
  ## not certain. For an address that was computed with an index it is the place of the index.
  result = nilPointer()
  var depth = vm.frames.len - 1
  var s = registers(vm, depth, pc, high(int32))
  var r = reg
  var at = pc
  var v = s.r[int(r)]
  var indexed = not isAddress
  for _ in 1 .. 50:
    let d = definition(vm.m, s.p, at, r)
    if d == Unclear: return
    if d == AtStart:
      if depth == 0 or int(r) >= s.p.sig.params.len: return
      let caller = vm.frames[depth-1]
      if caller.pc == 0: return
      let call = caller.p.code[caller.pc-1]
      if call.op notin {OpCall, OpCallReady, OpCallPtr} or caller.base + int(call.b) != vm.frames[depth].base: return
      dec depth
      at = caller.pc - 1
      s = registers(vm, depth, at, call.b)
      r = call.b + r
      continue
    let i = s.p.code[d]
    if i.op in Moves or i.op == OpObject: r = i.b
    elif i.op in {OpLea, OpArray} and isAddress:
      v = toScalar(toPointer(v) + -int(i.imm))
      r = i.b
    elif i.op == OpIndex and not indexed:
      if not valueAt(vm.m, s, d, i.c, 0, v): return
      r = i.c
      indexed = true
    elif i.op in Loads and indexed:
      var p = nilPointer()
      var loaded = unset()
      let size = if i.op == OpLoad8: 8 else: int(i.k)
      if loadedFrom(vm.m, s, d, 0, p) and not loadScalar(vm.m.mem, p, size, 1, loaded).failed and
          isSame(v, loaded, size): result = p
      return
    else: return
    at = d

proc copiedBlock(vm: Vm; pc: int; id: AllocId): AllocId =
  ## The heap block that the first item of the copy `id` comes from, `NoAlloc` if it is not certain.
  let top = vm.frames[vm.frames.len-1]
  let i = top.p.code[pc]
  let r = offset(vm.regs, top.base)
  var p = nilPointer()
  case i.op
  of OpStore: p = sourceOf(vm, pc, i.b, false)
  of OpCopy: p = settled(vm.m.mem, toPointer(r[int(i.b)]))
  of OpExtern: p = settled(vm.m.mem, toPointer(r[int(i.b)+1]))
  else: discard
  if p.prov != id and blockNumber(vm.m.mem, p.prov) > 0 and isAlive(vm.m.mem, p.prov): return p.prov
  # The items are copied by a hook of their own. Then a register has the address of the original.
  result = NoAlloc
  var base, size, own = 0'u64
  bounds vm.m.mem, id, base, own
  for k in 0 ..< int(top.p.nregs):
    let q = r[k].prov
    if q == id or q == NoAlloc or q == result or not isAlive(vm.m.mem, q) or blockNumber(vm.m.mem, q) == 0: continue
    bounds vm.m.mem, q, base, size
    if r[k].bits != base or size < own or not startAlike(vm.m.mem, id, q): continue
    if result != NoAlloc: return NoAlloc
    result = q

proc refusedSide(m: Machine; dest, src: int32; r: Regs; size: int): int32 =
  ## The register with the address that a copy did not accept. `copyBytes` checks the source first.
  if checkRead(m.mem, toPointer(r[int(src)]), size).failed: src else: dest

proc rejectedPlace(vm: Vm): string =
  ## Where the value was read that a check has just refused.
  let f = vm.failure
  if f.kind == InvalidValue:
    var base, size = 0'u64
    bounds vm.m.mem, f.alloc, base, size
    return placeText(vm, Pointer(address: base + uint64(f.detail), prov: f.alloc))
  result = ""
  if vm.frames.len == 0: return
  let top = vm.frames[vm.frames.len-1]
  if top.pc == 0 or top.pc > top.p.code.len: return
  let i = top.p.code[top.pc-1]
  let r = offset(vm.regs, top.base)
  var reg = -1'i32
  case f.kind
  of NullAccess, InvalidPointer, OutOfBounds:
    case i.op
    of OpLoad8, OpLoadU, OpLoadS, OpLoadValid, OpLoadBits, OpBound: reg = i.b
    of OpStore, OpStoreI, OpStoreBits, OpZero: reg = i.a
    of OpCopy: reg = refusedSide(vm.m, i.a, i.b, r, int(i.imm))
    of OpExtern:
      if CFn(i.a) in {FnMemcpy, FnMemmove, FnMemset}:
        reg = if f.kind == OutOfBounds: i.b + 2'i32
              elif CFn(i.a) == FnMemset: i.b
              else: refusedSide(vm.m, i.b, i.b + 1'i32, r, cast[int](r[int(i.b)+2].bits))
    else: discard
  of BadCall:
    if i.op == OpCallPtr: reg = i.a
  of DivByZero:
    if i.op in {OpDivS, OpDivU, OpModS, OpModU}: reg = i.c
  of BadConversion: reg = i.b
  else: discard
  if reg >= 0'i32:
    let isAddress = f.kind == OutOfBounds and i.op != OpBound and i.op != OpExtern
    let p = sourceOf(vm, top.pc - 1, reg, isAddress)
    if p.prov != NoAlloc and not isConst(vm.m.mem, p): result = placeText(vm, p)

proc valueText(vm: Vm; v: Scalar): string =
  const Largest = 1'i64 shl 52     ## a larger number is probably a float or a text
  let x = cast[int64](v.bits)
  if not v.init: "set to an uninitialised value"
  elif v.prov != NoAlloc: "set to a pointer to " & title(vm.m.mem, settled(vm.m.mem, toPointer(v)).prov)
  elif x > Largest or x < -Largest: "written"
  else: "set to " & $x

proc writeText(vm: Vm; pc: int; e: BlockEvent): string =
  let i = vm.frames[vm.frames.len-1].p.code[pc]
  if e.kind == Copied:
    let source = if e.source.prov == NoAlloc: "" else: placeText(vm, e.source)
    result = if e.source.address == 0'u64: "passed as an argument"
             elif source.len > 0: "copied from " & source
             else: "copied"
  elif i.op == OpExtern and CFn(i.a) != FnMemset: result = "written by the C function " & $CFn(i.a)
  else:
    result = valueText(vm, e.value)
    if i.op == OpStore:
      let p = sourceOf(vm, pc, i.b, false)
      let source = if p.prov == NoAlloc or p.prov == e.id: "" else: placeText(vm, p)
      if source.len > 0: result.add ", read from " & source

proc trackedPlace(vm: Vm): string =
  let t = vm.opts.track
  if t.name.len == 0: "block " & $t.heapBlock & "+" & $t.offset
  elif t.offset == 0: t.name
  else: t.name & "+" & $t.offset

proc keepWrite(vm: var Vm; site: Site; line: string) =
  const Kept = 3
  var at = 0
  while at < vm.writes.len and vm.writes[at].site != site: inc at
  if at == vm.writes.len: vm.writes.add Writes(site: site, count: 0, last: @[])
  inc vm.writes[at].count
  if vm.writes[at].last.len == Kept: vm.writes[at].last.delete 0
  vm.writes[at].last.add line

proc showEvent(vm: var Vm; pc: int) {.noinline.} =
  ## Something happened to the tracked block or variable, to any block for `--costs`, or to the location of a parameter
  ## for `--exclusive`.
  const Depth = 40         ## most of the frames may be in the standard library
  let e = vm.m.mem.event
  vm.m.mem.event.kind = NoEvent
  if vm.frames.len == 0: return
  if e.kind == Intruded:
    setChanged vm.m.mem.loans, int32(heapSite(vm, pc))
    return
  if e.kind in {Made, FirstRead}:
    countEvent vm, pc, e
    return
  if e.kind == Filled:
    setSource vm.m.mem, e.id, copiedBlock(vm, pc, e.id)
    return
  let top = vm.frames.len - 1
  let isWrite = e.kind in {Written, Copied}
  var what = if isWrite: writeText(vm, pc, e) else: eventText(vm.m, vm.frames[top].p, pc, e)
  if what.len == 0: return
  if not isWrite: noteCount vm, pc, e
  if isWrite and vm.threads.list.len > 1: what.add " by " & threadName(vm.threads.current)
  var places: seq[Place] = @[]
  addPlaces vm.m, vm.frames[top].p, pc, places
  for i in countdown(top - 1, max(top - Depth, 0)):
    addPlaces vm.m, vm.frames[i].p, callPc(vm.frames[i]), places
  if isWrite: keepWrite vm, siteOf(vm.m.mem, e.id), eventLine(trackedPlace(vm) & " " & what, places)
  else: writeMessage eventLine("block " & $vm.opts.track.heapBlock & " " & what, places)

proc shownHistory(o: Options): int =
  ## The number of the heap block, 0 if `--track` asks for a place.
  if o.track.offset < 0: o.track.heapBlock else: 0

proc addCreator(vm: Vm; r: var Report) =
  let p = vm.threads.list[r.thread].creator
  if p != nil and r.threads.len == 0:
    r.created = p.positions[positionIndex(vm.m, p, vm.threads.list[r.thread].creatorPc)].userPos

proc makeNote(vm: Vm; note, msg: string): Report =
  ## No error, but where the program is.
  result = Report(note: note, msg: msg, stack: @[], omitted: 0, origins: @[], unset: @[], otherPos: noPos(),
                  steps: @[], threads: @[], thread: vm.threads.current, created: noPos(), forkedAt: vm.forkedAt,
                  seed: vm.opts.seed, threaded: vm.threads.list.len > 1)

proc noteFailedCheck(vm: var Vm) {.noinline.} =
  ## The program ends itself. The frames are gone when the output of the program has been written.
  if vm.ordered and vm.threads.orders.ended: return      # another thread, the exit code is known already
  var r = makeNote(vm, "failed-check", "a failed check ended the program with exit code " & $vm.host.exitCode)
  r.stack = callStack(vm.m, vm.frames, r.omitted)
  let first = failedCheck(r.stack)
  if first < 0: return
  for i in 0 ..< first: r.stack.delete 0
  addCreator vm, r
  vm.failedCheck = r

proc stopReport(vm: Vm): Report =
  result = makeNote(vm, "stopped", "stopped by " & signalName(vm.stoppedBy))
  if vm.threads.alive > 1: addThreads vm, result
  else: result.stack = callStack(vm.m, vm.frames, result.omitted)
  addCreator vm, result

proc foundKey(vm: Vm): uint64 =
  ## Tells the process that started this run what the error is and where: in the library and in the program.
  result = 0'u64
  let n = vm.frames.len
  if vm.opts.batch == nil or n == 0: return
  let inner = vm.frames[n-1].p
  let outer = vm.frames[programFrame(vm)]
  result = errorKey(vm.failure.kind, [inner.positions[positionIndex(vm.m, inner, callPc(vm.frames[n-1]))].pos,
                                      outer.p.positions[positionIndex(vm.m, outer.p, callPc(outer))].userPos])

proc isInStack(stack: seq[Place]; pos: SrcPos): bool =
  result = false
  for place in stack:
    if place.pos.line == pos.line and place.pos.file == pos.file: return true

proc isTestOf(m: Machine; test, called: ProcPtr): bool =
  ## The compiler has a second version of a proc without the check of `requires`, for the calls that it has proven.
  m.prog.pool.symString(test.sym) == derived(m.prog.pool.symString(called.sym), "body")

proc parameterValue(vm: Vm; i: int; value: var SavedValue): bool =
  ## Of the proc that runs, with its text. False if there is none.
  let top = vm.frames[vm.frames.len-1]
  let v = offset(vm.regs, top.base + i)[0]
  var typ = default(Cursor)
  var size = 0
  let inMemory = parameter(vm.m, top.p[], i, typ, size)
  value = SavedValue(blocks: @[], text: "", site: NoSite, hashed: false)
  result = v.init and save(vm.m, v, inMemory, size, value)
  if result: discard describe(vm.m, value, typ)

proc compareResults(vm: var Vm) =
  var a, b = SavedValue(blocks: @[], text: "", site: NoSite, hashed: false)
  if parameterValue(vm, 0, a) and parameterValue(vm, 1, b) and a.text != b.text: noteDifferent vm.m.contracts

proc describeContract(vm: Vm; r: var Report) =
  ## A false `requires` is the mistake of the caller. For any other clause the first line is the one with the clause.
  let top = vm.frames[vm.frames.len-1]
  let c = contractOf(vm.m.contracts, vm.m.prog.pool.symString(top.p.sym))
  r.msg = message(c)
  for i in 0 ..< min(c.values.len, top.p.sig.params.len):
    var value = SavedValue(blocks: @[], text: "", site: NoSite, hashed: false)
    if parameterValue(vm, i, value): r.values.add c.values[i] & " is " & shortText(value)
  var frames = Frames(data: vm.frames.data, len: vm.frames.len - 1, cap: vm.frames.cap)
  let tester = frames[frames.len-1].p
  let isProc = isTester(vm.m.contracts, vm.m.prog.pool.symString(tester.sym)) and c.owner.len > 0
  if isProc:
    dec frames.len
    if frames.len > 0 and isTestOf(vm.m, tester, frames[frames.len-1].p): dec frames.len
  r.stack = callStack(vm.m, frames, r.omitted)
  if c.kind == "requires":
    r.steps.add Step(text: "the clause is", pos: c.pos)
    r.help = RequiresHelp
  elif c.kind == "ensures":
    if isProc: r.stack = @[Place(pos: c.pos, inlinedFrom: noPos(), procName: c.owner)] & r.stack
    r.help = EnsuresHelp

proc makeReport(vm: Vm): Report {.noinline.} =
  if vm.m.traced:   # the report reads the instructions
    for i in 0 ..< vm.m.procs.len: untrace vm.m.procs[i]
  let f = vm.failure
  let me = vm.threads.current
  let about = realId(vm.m.mem, f.alloc)
  var r = Report(kind: f.kind, msg: f.msg, stack: @[], omitted: 0, origins: origins(vm.m.mem, about),
                 unsetName: "", unset: @[], heapBlock: ownNumber(vm.m.mem, about),
                 place: rejectedPlace(vm), other: "", otherPos: noPos(), steps: @[], threads: @[],
                 thread: me, created: noPos(), forkedAt: vm.forkedAt, seed: vm.opts.seed,
                 threaded: vm.threads.list.len > 1, order: orderText(vm.threads.orders), switches: vm.opts.switches)
  if f.kind == Deadlock and vm.threads.alive > 1: addThreads vm, r
  else: r.stack = callStack(vm.m, vm.frames, r.omitted)
  if f.kind == UninitUse and vm.unset != NoSite:
    r.unsetName = siteName(vm.m.mem, vm.unset)
    addOrigin vm.m.mem, Allocated, vm.unset, r.unset
  if f.kind in {UseAfterFree, DoubleFree} and vm.frames.len > 0:
    let i = vm.frames.len - 1
    let p = vm.frames[i].p
    if countsReferences(p.positions[positionIndex(vm.m, p, callPc(vm.frames[i]))].pos.file): r.help = CountHelp
  if f.kind == UseAfterFree and about != NoAlloc:
    if classOf(vm.m.mem, about) == StackVar: r.help = VariableHelp
    elif title(vm.m.mem, about).startsWith("global"): r.help = ThreadVarHelp
  if f.kind == OutOfBounds and f.msg.endsWith(UnusedRoom): r.help = CapacityHelp
  if isWrongKind(f):
    r.help = ArgumentHelp
    if f.detail != 0'i32:
      r.other = "call with this argument"
      r.otherPos = sitePos(vm.m.mem, Site(f.detail))
  if f.kind == LockOrder: addCircle vm, r
  if f.kind == Deadlock: addAbandoned vm, r
  if f.kind == LockKept: addHeld vm, r, me, vm.heldAtEnd
  if f.kind == DataRace:
    r.other = accessName(vm)
    r.otherPos = sitePos(vm.m.mem, vm.other.site)
  if f.kind == LostUpdate:
    r.other = "write by " & threadName(vm.lost.thread)
    r.otherPos = sitePos(vm.m.mem, vm.lost.writtenAt)
    r.steps.add Step(text: threadName(me) & " had read the old value",
                     pos: sitePos(vm.m.mem, vm.lost.readAt))
  if f.kind == ChangedParam:
    let change = Site(changedAt(vm.m.mem.loans))
    if change != NoSite: r.other = "other write"
    r.otherPos = sitePos(vm.m.mem, change)
    for caller in callersOf(vm.m.mem, change):
      if not isInStack(r.stack, caller): r.steps.add Step(text: "in the call", pos: caller)
    r.heapBlock = 0
  if r.place == trackedPlace(vm) or "block " & r.place == trackedPlace(vm): r.place = ""
  r.showsHistory = r.heapBlock > 0 and r.heapBlock == shownHistory(vm.opts)
  addCreator vm, r
  if vm.test.failed: describeTest vm, r
  if f.kind == BrokenLaw: describeLaw vm.m, r
  if f.kind == BrokenContract: describeContract vm, r
  result = r

proc callFromHost(vm: var Vm; id: int32; free: int): Outcome =
  ## Calls a proc without parameters. Its registers begin at `free`.
  let q = procPtr(vm.m, id)
  if q.kind != LengProc: return Done
  let b = vm.opts.batch
  if b != nil and not q.ready: noteLearned b, q.sym
  if not q.ready: prepare vm.m, id
  if free + int(q.nregs) + 10000 > vm.regCount:
    vm.failure = failure(TooDeep, "the calls are " & $vm.frames.len & " deep, there is no room to call " & q.name)
    return Failed
  result = runPending(vm, free)
  if result != Done: return
  clearVariables q, offset(vm.regs, free)
  vm.frames.add Frame(p: q, base: free, pc: 0, dest: -1'i32)
  result = exec(vm)

proc flushProgram(vm: var Vm) =
  ## The program keeps its output in a buffer of its own.
  let s = findExport(vm.m.prog, "nimFlushStdStreams")
  if s == NoSymId: return
  let failed = vm.failure
  let frames = vm.frames
  let free = freeRegister(vm)
  vm.frames = noFrames()
  vm.steps = 0'i64
  vm.opts.maxSteps = 1000000'i64
  inc vm.fixed
  vm.watch = false
  setStop vm
  discard callFromHost(vm, procId(vm.m, s), free)
  dec vm.fixed
  cFree cast[pointer](vm.frames.data)
  vm.frames = frames
  vm.failure = failed

proc usedRegisters(frames: Frames; i: int; exits: bool): int =
  ## Those behind the arguments of a call are free in the caller, but they keep the values of earlier calls. `exits`:
  ## the frame on top called `exit`. Of another thread it is not known whether the last instruction was the call before.
  let f = frames[i]
  result = int(f.p.nregs)
  if i + 1 < frames.len: result = min(result, frames[i+1].base - f.base + int(frames[i+1].p.sig.params.len))
  elif exits and f.pc > 0 and f.p.code[f.pc-1].op == OpExtern:
    let call = f.p.code[f.pc-1]
    result = min(result, int(call.b) + int(call.imm))

proc addRoots(frames: Frames; regs: Regs; exits: bool; roots: var seq[Pointer]) =
  for i in 0 ..< frames.len:
    let r = offset(regs, frames[i].base)
    for k in 0 ..< usedRegisters(frames, i, exits):
      if r[k].prov != NoAlloc: roots.add toPointer(r[k])

proc stackCall(vm: var Vm; f: CFn; a: Regs; dest: var Scalar): Failure =
  ## What the collector of `--mm:refc` asks about the stack. The first word of a search has the number 0.
  result = checkArgs(f, a, 2)
  if result.failed: return
  let i = cast[int](a[0].bits)
  let me = vm.threads.current
  if i == 0:
    var roots: seq[Pointer] = @[]
    addRoots vm.frames, vm.regs, false, roots
    while vm.stackWords.len <= me: vm.stackWords.add @[]
    vm.stackWords[me] = pointersFrom(vm.m.mem, roots)
  if i < vm.stackWords[me].len:
    dest = number(1)
    result = storeScalar(vm.m.mem, toPointer(a[1]), 8, 8, toScalar(vm.stackWords[me][i]))

include hookruns
include lawruns

proc countShift(m: Machine): int =
  ## See `references`.
  if hasFile(m.prog, "/std/system/orc.nim") or hasFile(m.prog, "/std/system/yrc.nim"): 4 else: 0

proc countedReferences(m: Machine; id: AllocId; shift: int): int =
  ## What the count of a `ref` object says, 0 for any other block.
  const Most = 1'i64 shl 32     ## the word has been overwritten if there are more
  var word = 0'u64
  if not countWord(m.mem, id, word): return 0
  let n = (cast[int64](word) shr int64(shift)) + 1'i64
  result = if n > 0'i64 and n < Most: int(n) else: 0

proc lostReferences(m: Machine; id: AllocId; pointers: seq[int32]; shift: int): int =
  ## What the count says if there is no pointer to the object, else 0. While there is one, a higher count is no error:
  ## its owner may have called `GC_ref` too and release both.
  if pointers[int(id)] > 0'i32: 0 else: countedReferences(m, id, shift)

proc lostText(counted: int): string =
  "counts " & plural(counted, "reference") & ", but " &
    (if counted == 1: "it does not exist any more" else: "none of them exists any more")

proc leakReport(m: Machine; g: LeakGroup; tracked: int; pointers: seq[int32]; shift: int;
                known: var EnvTypes): Report =
  const ShownBlocks = 6
  result = Report(kind: Leak, msg: "", stack: @[], omitted: 0, origins: @[], steps: @[])
  if g.isCycle:
    let shown = min(g.blocks.len, ShownBlocks)
    for i in 0 ..< shown:
      let number = blockNumber(m.mem, g.blocks[i])
      let next = blockNumber(m.mem, g.blocks[(i + 1) mod g.blocks.len])
      var step = Step(text: "block " & $number & " refers to block " & $next, pos: noPos(), fromBlock: number,
                      toBlock: next)
      for origin in origins(m.mem, g.blocks[i]):
        step.pos = origin.pos
        step.callers = origin.callers
      result.steps.add step
    result.omittedSteps = g.count - shown
    result.capture = captureNote(m, known, g.markedWay)
    result.help = if result.capture.heapBlock == 0: CycleHelp
                  elif result.capture.holderBlock == result.capture.heapBlock: OwnClosureHelp
                  else: ClosureHelp
    result.msg = if g.count == 1: "heap block of " & plural(g.bytes, "byte") & " refers to itself and is not reachable"
                 else: plural(g.count, "heap block") & ", " & plural(g.bytes, "byte") &
                       " in total, refer to each other and are not reachable"
  else:
    result.origins = origins(m.mem, g.blocks[0])
    result.heapBlock = ownNumber(m.mem, g.blocks[0])
    result.showsHistory = result.heapBlock == tracked
    result.msg = title(m.mem, g.blocks[0]) & " is not reachable and was not freed"
    if g.threadVar >= 0:
      let s = m.threadVars[g.threadVar]
      result.help = threadVarHelp(symName(m.prog, s), posOf(m.prog, findDecl(m.prog, s)))
    else:
      let counted = lostReferences(m, g.blocks[0], pointers, shift)
      if counted > 0: result.help = "the object " & lostText(counted) & ". " & LostRefHelp
  if g.behind > 0:
    result.msg.add ", with " & plural(g.behind, "more lost block") & " behind " &
      (if g.count == 1: "it, " else: "them, ") & plural(g.behindBytes, "byte") & " in total"
  if g.more > 0:
    result.count = g.more + 1
    result.msg.add "; " & plural(g.more, "more leak") & " of the same origin, " & plural(g.moreBytes, "byte") &
      " in total"

proc lostBlocks(m: Machine; roots: seq[Pointer]): seq[AllocId] =
  result = @[]
  for id in leaks(m.mem, roots):
    # The start of a library module allocates once, and the program cannot free that.
    if not isLibrary(allocatedAt(m.mem, id)): result.add id

proc totalSize(m: Machine; blocks: seq[AllocId]): int =
  result = 0
  for id in blocks:
    var base, size = 0'u64
    bounds m.mem, id, base, size
    result += int(size)

proc addIntended(m: Machine; lost: seq[AllocId]; roots: var seq[Pointer]) =
  ## A block that is lost on purpose keeps what it refers to.
  var marks = initMarks()
  for id in lost:
    if isIntended(marks, m.mem, id):
      var base, size = 0'u64
      bounds m.mem, id, base, size
      roots.add Pointer(address: base, prov: id)

proc printLeaks(vm: var Vm; lost: seq[AllocId]) =
  var environments: seq[AllocId] = @[]
  var known = initTable[int32, SymId]()
  for id in lost:
    if isEnvironment(vm.m, known, id): environments.add id
  let groups = groupLeaks(vm.m.mem, lost, vm.endedVars, environments)
  let shown = if vm.opts.style.json: groups.len else: min(groups.len, 20)
  let pointers = countPointers(vm.m.mem)
  let shift = countShift(vm.m)
  for i in 0 ..< shown: print leakReport(vm.m, groups[i], shownHistory(vm.opts), pointers, shift, known), vm.opts.style
  if groups.len > shown: writeMessage "lengi: ... and " & plural(groups.len - shown, "more leak") & "\n"

proc allRoots(vm: Vm; stopped: bool): seq[Pointer] =
  ## Everything that the program can use without a pointer in memory. `stopped`: the program did not come to its end,
  ## so the thread on top can be anywhere, and the result of an ended thread can still be asked for.
  var roots: seq[Pointer] = @[]
  for i in 0 ..< vm.m.globalIds.len: roots.add vm.m.globalIds[i]
  for i in 0 ..< vm.threads.list.len:
    for k in 0 ..< vm.threads.list[i].tls.len: roots.add vm.threads.list[i].tls[k]
    if stopped and vm.threads.list[i].result.prov != NoAlloc: roots.add toPointer(vm.threads.list[i].result)
    if i == vm.threads.current: addRoots vm.frames, vm.regs, not stopped, roots
    elif not isEnded(vm.threads, i): addRoots vm.stacks[i].frames, vm.stacks[i].regs, false, roots
  result = roots

proc reportLeaks(vm: var Vm; stopped = false): bool =
  var roots = allRoots(vm, stopped)
  let all = lostBlocks(vm.m, roots)
  let known = roots.len
  addIntended vm.m, all, roots
  let lost = if roots.len > known: lostBlocks(vm.m, roots) else: all
  result = lost.len > 0
  let b = vm.opts.batch
  if result and b != nil: noteFound b, errorKey(Leak, [allocatedAt(vm.m.mem, lost[0])])
  if result: printLeaks vm, lost
  if result and stopped: printStopped vm.opts.style
  if roots.len > known:
    printIntended all.len - lost.len, totalSize(vm.m, all) - totalSize(vm.m, lost), vm.opts.style

proc stoppedAnywhere(vm: Vm; last: Outcome): bool =
  ## By a signal or by `--max-steps`, in a run of its own that tests no hooks. The leak check is possible there.
  let limit = last == Failed and vm.failure.kind == StepLimit
  result = (last == Stopped or limit) and vm.opts.batch == nil and not vm.ordered and not vm.test.runs and
    not vm.test.failed

proc printUnchecked(vm: Vm) =
  ## The procs with the pragma `noAlloc` that never ran as procs of their own.
  var names: seq[string] = @[]
  for symbol in uncheckedBorrow(vm.m.noAllocs): names.add shortName(symbol)
  sort names
  printNoAllocUnchecked names, vm.opts.style

proc reportAbandoned(vm: Vm): bool =
  ## The first lock that nobody released after its thread had ended.
  result = false
  let b = vm.opts.batch
  for a in vm.abandoned:
    if isAbandoned(vm, a):
      var r = a.report
      r.order = orderText(vm.threads.orders)   # with what came after the end of the thread
      print r, vm.opts.style
      if b != nil: noteFound b, a.key
      return true

proc showWrites(vm: Vm; site: Site; size: int) =
  for w in vm.writes:
    if w.site == site:
      if w.count > w.last.len:
        writeMessage "lengi: " & trackedPlace(vm) & " was written " & $w.count & " times, the last " &
          $w.last.len & " were:\n"
      for line in w.last: writeMessage line
      return
  let problem = if vm.opts.track.offset < size: " was never written"
                else: " is behind the end, there are only " & plural(size, "byte")
  writeMessage "lengi: " & trackedPlace(vm) & problem & "\n"

proc endVariable(vm: Vm) =
  let sites = vm.m.mem.trackedVars
  if sites.len == 0:
    writeMessage "lengi: no variable " & vm.opts.track.name & " was created. A parameter or the variable of a `for` " &
      "loop may have no memory of its own\n"
  for i in 0 ..< sites.len:
    if sites.len > 1:
      writeMessage "lengi: variable " & vm.opts.track.name & " of " & show(sitePos(vm.m.mem, sites[i])) & ":\n"
    showWrites vm, sites[i], vm.m.mem.trackedSizes[i]

proc addManual(s: var string; calls: ManualCalls; name: string) =
  for i in 0 ..< calls.places.len:
    s.add "  " & name & " at " & calls.places[i]
    if calls.counts[i] > 1: s.add ", " & $calls.counts[i] & " times"
    s.add "\n"

proc showLost(vm: var Vm; number: int) =
  ## The program cannot reach the block. If the calls of `GC_ref` without `GC_unref` are as many as the references that
  ## are left, all others have a counterpart.
  let counted = lostReferences(vm.m, blockOf(vm.m.mem, number), countPointers(vm.m.mem), countShift(vm.m))
  if counted == 0: return
  var s = "lengi: block " & $number & " " & lostText(counted) & "\n"
  if not vm.unclearCalls and vm.refCalls.count - vm.unrefCalls.count == counted:
    s.add "lengi: " & plural(vm.refCalls.count, "call") & " of GC_ref and " & plural(vm.unrefCalls.count, "call") &
      " of GC_unref for block " & $number & "\n"
    addManual s, vm.refCalls, "GC_ref"
    addManual s, vm.unrefCalls, "GC_unref"
  writeMessage s

proc showKeepers(vm: var Vm; number: int) =
  ## The tracked block is still there at the end.
  const Shown = 10
  let way = wayTo(vm.m.mem, allRoots(vm, false), blockOf(vm.m.mem, number))
  var s = "lengi: block " & $number & " was not freed"
  if way.len == 0: s.add ", the program cannot reach it any more\n"
  elif way.len == 1: s.add ", a running proc has a pointer to it\n"
  else:
    s.add ", it is kept by\n"
    for i in 0 ..< way.len - 1:
      if i == Shown and way.len - 1 > Shown + 1:
        s.add "  ... " & $(way.len - 2 - i) & " more blocks\n"
        break
      let pos = allocatedAt(vm.m.mem, way[i][0])
      let id = blockNumber(vm.m.mem, way[i][0])
      let offset = if way[i][1] > 0: "+" & $way[i][1] else: ""
      if id > 0: s.add "  block " & $id & offset & ", allocated at " & show(pos) & "\n"
      else: s.add "  " & title(vm.m.mem, way[i][0]) & (if way[i][1] > 0: ", at offset " & $way[i][1] else: "") & "\n"
  writeMessage s
  if way.len == 0: showLost vm, number

proc endHistory(vm: var Vm; outcome: Outcome) =
  let number = vm.opts.track.heapBlock
  if vm.opts.track.name.len > 0: endVariable vm
  elif number > vm.m.mem.heapBlocks:
    writeMessage "lengi: block " & $number & " was not allocated, the program allocated " &
      plural(vm.m.mem.heapBlocks, "block") & "\n"
  elif vm.opts.track.offset >= 0:
    showWrites vm, (if vm.writes.len > 0: vm.writes[0].site else: NoSite), vm.m.mem.trackedSizes[0]
  elif outcome != Failed and blockOf(vm.m.mem, number) != NoAlloc: showKeepers vm, number

proc startGlobals(vm: var Vm): Outcome =
  ## All global variables get their value before `main`, as in C. Constants and thread variables get it when they are
  ## seen for the first time.
  for s in initOrder(vm.m.prog):
    if importName(vm.m.prog, s).len == 0 and findDecl(vm.m.prog, s).stmtKind notin {ConstS, TvarS}:
      discard globalVar(vm.m, s)
  result = runPending(vm, 16)

proc exitProcs(vm: var Vm): Outcome =
  ## What the program registered with `atexit`, the last one first. One that calls `exit` ends there, the others still run.
  result = Done
  while vm.host.atExit.len > 0:
    let v = vm.host.atExit.pop()
    vm.host.exited = false      # set by `exit`, the calls of this proc must not stop at once
    var id = -1'i32
    let f = findRunnable(vm, v, Sig(params: @[], ret: voidTy(), varargs: false), "atexit with", id)
    if f.failed:
      vm.failure = f
      return Failed
    let last = callFromHost(vm, id, freeRegister(vm))
    if last != Done: result = last
    if last != Done and (last != Exited or vm.host.atOnce): return

proc destructors(vm: var Vm): Outcome =
  ## They come behind everything from `atexit`.
  result = Done
  if vm.m.prog.cUnits.len == 0: return
  for s in callsAround(vm.m.prog, atEnd = true):
    vm.host.exited = false
    let last = callFromHost(vm, procId(vm.m, s), freeRegister(vm))
    if last != Done: result = last
    if last != Done and (last != Exited or vm.host.atOnce): return

proc start(vm: var Vm; args: seq[string]): Outcome =
  if args.len > 0: vm.host.programName = args[0].substr(args[0].rfind('/') + 1)
  vm.m.environ = allocate(vm.m.mem, 8, 8, Global, newSite(vm.m.mem, "environ", noPos()))
  let envp = fillEnviron(vm.m)
  if vm.m.prog.emitProblem.len > 0: refuseEmit vm.m, moduleEmits(vm.m.prog)[vm.m.prog.emitProblemAt]
  result = startGlobals(vm)
  if result != Done: return
  if moduleStatements(vm.m.prog).len > 0:
    topLevel vm.m, moduleStatements(vm.m.prog), moduleStatementsProblem(vm.m.prog)
    result = runPending(vm, 16)
    if result != Done: return
  if vm.m.prog.cUnits.len > 0:
    for s in callsAround(vm.m.prog, atEnd = false):
      let early = procId(vm.m, s)
      prepare vm.m, early
      result = runPending(vm, 16)
      if result != Done: return
      let count = vm.m.procs[early].sig.params.len      # they get the same as `main`
      if count > 0: vm.regs[0] = number(args.len)
      if count > 1: vm.regs[1] = toScalar(cStrings(vm.m, args))
      if count > 2: vm.regs[2] = toScalar(envp)
      result = callFromHost(vm, early, 0)
      if result != Done: return
  let id = procId(vm.m, mainProc(vm.m.prog))
  let p = vm.m.procs[id]
  prepare vm.m, id
  result = runPending(vm, 16)
  if result != Done: return
  let argv = cStrings(vm.m, args)
  let count = p.sig.params.len        # in C it can have fewer than 3
  if count > 0: vm.regs[0] = number(args.len)
  if count > 1: vm.regs[1] = toScalar(argv)
  if count > 2: vm.regs[2] = toScalar(envp)
  clearVariables addr p[], vm.regs
  vm.frames.add Frame(p: addr p[], base: 0, pc: 0, dest: -1'i32)
  result = exec(vm)
  if result == Done and not vm.regs[0].init:
    vm.frames.add Frame(p: addr p[], base: 0, pc: p.code.len, dest: -1'i32)   # for the position
    vm.failure = failure(UninitUse, "the exit code of the program")
    vm.unset = originOf(vm.regs[0])
    result = Failed

proc freeStacks(vm: Vm) =
  free Stack(frames: vm.frames, regs: vm.regs)
  for i in 0 ..< vm.stacks.len: free vm.stacks[i]
  for i in 0 ..< vm.spareStacks.len: free vm.spareStacks[i]

proc noCalls(): ManualCalls = ManualCalls(count: 0, places: @[], counts: @[])

proc newVm(prog: Program; opts: Options; regs: Regs): Vm =
  result = Vm(m: newMachine(prog, opts.seed), host: initHost(), opts: opts, regs: regs, frames: noFrames(),
              failure: ok(), unset: NoSite, threads: initThreads(opts.seed, opts.orders),
              stacks: @[Stack(frames: noFrames(), regs: nil)], regCount: RegCount, family: initFamily(),
              signals: initSignals(), forkedAt: noPos(), raced: ok(), refCosts: initRefCosts(), calls: initCalls(),
              growth: initGrowth(), endedVars: initTable[int, int](), refCalls: noCalls(), unrefCalls: noCalls(),
              ordered: opts.orders.mode != Off, parked: -1, updates: initLostUpdates(), turns: initTurns())
  # all of them look for pointers in registers
  result.m.clearsAll = opts.leaks or opts.exclusive or opts.arrayBounds or tracks(opts.track)
  if opts.notes != nil: result.threads.plan = initPlan(opts.notes)
  if opts.switches.len > 0:
    var choices: seq[Choice] = @[]
    discard parseChoices(opts.switches, choices)
    follow result.threads.plan, choices
  result.m.noAllocs = noAllocProcs(prog.dir & "/../..")
  result.m.countsRefs = opts.costs
  result.m.countsCalls = opts.budget or opts.growth
  result.growth.on = opts.growth
  result.m.notesLines = opts.coverage != NoLines
  result.m.hookChecks.on = opts.hooks
  if opts.laws:
    result.m.laws.on = true
    result.m.laws.sources = lawSources(prog.dir & "/../..")
  if opts.contracts:
    result.m.contracts = readContracts(prog.dir & "/../..")
    result.m.contracts.trial = opts.trial
  if opts.exclusive:
    result.m.mem.loans.on = true
    result.m.mem.hasAliases = true
    result.m.varParams = varParams(prog.dir & "/../..")
  if opts.arrayBounds:
    start result.m.mem.parts
    result.m.mem.hasAliases = true
  if opts.maxHeap > 0: result.m.heapRoom = opts.maxHeap * 1024 * 1024
  result.m.faults = opts.faults
  if opts.faults.on and result.m.heapRoom < 0: result.m.heapRoom = high(int) div 2    # `heapAlloc` asks with a limit

proc checkThreads(vm: var Vm): Outcome =
  ## The main thread has returned, which stops all other threads wherever they are.
  let left = unfinished(vm.threads)
  if left.len == 0: return Done
  let first = left[0]
  let frames = vm.stacks[first].frames
  let doing = if isWaiting(vm.threads, first): "still waits for " & reason(vm.threads, first)
              elif frames.len == 1 and frames[0].pc == 0: "has not started yet"
              else: "still runs"
  let others = if left.len > 1: ", and " & $(left.len - 1) & " more" else: ""
  switchTo vm, first
  vm.failure = failure(UnfinishedThread, "the main thread ended, but " & threadName(first) & " " & doing & others)
  result = Failed

proc runOthers(vm: var Vm): Outcome =
  ## Until the thread `parked` has its turn, or nobody can go on.
  while true:
    result = schedule(vm)
    if result == Done: result = exec(vm)
    if result != Done: break
  if result == Back: result = Done

proc comeToTheEnd(vm: var Vm): Outcome =
  ## With --all-orders: the main thread has returned, and that waits for its turn as everything else.
  vm.parked = vm.threads.current
  arrive vm.threads.orders, vm.parked, lastPoint()
  result = runOthers(vm)

proc runOut(vm: var Vm): Outcome =
  ## With --all-orders: the program is over, which can stop the other threads anywhere. They go on for as long as they
  ## can, so that none of their errors is missed. Without this every place where they can stop would be an order.
  ## Those of the library wait for work without an end, so they stop.
  let me = vm.threads.current
  let code = vm.host.exitCode
  let exited = vm.host.exited
  let atOnce = vm.host.atOnce
  if vm.parked >= 0: vm.threads.orders.where[vm.parked] = Suspended
  vm.parked = me
  vm.threads.orders.ended = true
  vm.threads.orders.where[me] = Suspended
  stopLibrary vm.threads, me
  while true:
    vm.host.exited = false
    result = runOthers(vm)
    if result != Exited: break
    vm.threads.orders.where[vm.threads.current] = Suspended
  if result in {Failed, Stopped}: return
  if vm.threads.current != me: switchTo vm, me
  vm.host.exitCode = code
  vm.host.exited = exited
  vm.host.atOnce = atOnce

proc failsCheck(vm: Vm): bool =
  ## The program ends itself because of a wrong index, a failed assertion and the like.
  for i in 0 ..< vm.frames.len:
    let file = posOf(vm.m.prog, vm.frames[i].p.decl).file
    if file.endsWith("/std/system/panics.nim") or vm.frames[i].p.name == "raiseAssert": return true
  result = false

proc finish(vm: var Vm; outcome: Outcome): Outcome =
  ## What the C library does at the end of a program.
  result = outcome
  if result == Exited and vm.opts.batch != nil and failsCheck(vm):
    vm.failure = failure(Panic, "a check in the program failed")
    return Failed
  if result == Done or (result == Exited and not vm.host.atOnce):
    for step in 1 .. 2:
      let last = if step == 1: exitProcs(vm) else: destructors(vm)
      if last != Done: result = last
      if last != Done and (last != Exited or vm.host.atOnce): break
  let ordered = vm.ordered and vm.threads.races.active
  if ordered and result == Done: result = comeToTheEnd(vm)
  if result == Done: result = checkThreads(vm)
  if ordered and result in {Done, Exited}:
    let last = runOut(vm)
    if last != Done: result = last
  if result == Failed or not vm.host.atOnce:
    flushPrinted vm.host
    flushFiles()
  if result != Failed:
    let f = writeMappings(vm.m, vm.host)
    if f.failed:
      vm.failure = f
      result = Failed

proc endProcess(vm: var Vm; ending: Ending): Ending =
  ## A child process ends here. The first process also answers for its children.
  result = ending
  let found = ending.finding != NothingFound
  if vm.family.isChild:
    if found: noteFinding vm.family, ord(ending.finding)
    if found and vm.opts.restart.isAgain: noteForStarter vm.opts.restart, ord(ending.finding)
    leave ending.code, vm.host.atOnce
  let ofChild = Finding(findingOfChild(vm.family))
  if not found and ofChild != NothingFound:
    writeMessage "lengi: a child process ended with a report\n"
    result = endingWith(ofChild)
  if vm.opts.restart.isAgain and result.finding != NothingFound: noteForStarter vm.opts.restart, ord(result.finding)
  finish vm.family

proc failedPlace(vm: Vm; site: Site): string =
  var origins: seq[Origin] = @[]
  addOrigin vm.m.mem, Allocated, site, origins
  if origins.len == 0: return "?"
  result = show(origins[0].pos)
  for i in 0 ..< origins[0].callers.len:
    result.add (if i == 0: ", called from " else: " and ") & show(origins[0].callers[i])

proc failedLine(vm: Vm; c: Counter; what, done: string): string =
  result = "lengi: " & what & " " & $c.failAt
  if c.failed == 0: return result & " was not reached, the program made " & plural(c.seen, what) & "\n"
  if c.failed > 1: result.add " and the " & $(c.failed - 1) & " after it"
  result.add " " & done & (if c.failed > 1: ", the first at " else: " at ") & failedPlace(vm, Site(c.site)) & "\n"

proc endFaults(vm: Vm) =
  ## Says which call failed on purpose, for the reader of a report and for the search that made this run.
  noteSteps vm.m.faults, vm.steps
  let allocs = vm.m.faults.allocs
  let calls = vm.m.faults.calls
  if allocs.failAt > 0: writeMessage failedLine(vm, allocs, "allocation", "returned nil")
  if calls.failAt > 0:
    let f = CFn(calls.what)
    writeMessage failedLine(vm, calls, "call", "failed, " & $f & " with errno " & $errorOf(f))

proc run*(prog: Program; args: seq[string]; opts: Options): Ending =
  let regs = cMalloc(RegCount * sizeof(Scalar))
  if regs == nil:
    writeMessage "lengi: not enough memory\n"
    return endingWith(UnsupportedFound)
  keepStderr()
  var vm = newVm(prog, opts, regs)
  listen addr vm.stopAt
  let own = opts.batch
  if own == nil: catchStops()     # Ctrl-C ends the search or the list of inputs at once
  setStop vm
  vm.m.traced = own != nil and own.trace != nil
  if opts.costs or opts.budget: countCosts vm.m.mem
  elif tracks(opts.track): trackBlock vm.m.mem, opts.track.heapBlock, opts.track.offset
  if opts.growth: setWatch vm
  vm.m.trackName = opts.track.name
  if opts.leaks or opts.laws or shownHistory(opts) > 0: markRefs vm.m.mem
  let outcome = start(vm, args)
  result = Ending(code: (if outcome == Done: int(vm.regs[0].bits and 0xff'u64) else: 0), finding: NothingFound)
  var last = finish(vm, outcome)
  if opts.laws and last in {Done, Exited} and not vm.family.isChild and testLastLaws(vm) == Failed: last = Failed
  case last
  of Done: discard
  of Exited, Back: result.code = vm.host.exitCode
  of Failed:
    if vm.ordered and vm.failure.kind == StepLimit: tooLong vm.threads.orders
    flushProgram vm
    print makeReport(vm), vm.opts.style
    if own != nil: noteFound own, foundKey(vm)
    result = endingWith(if vm.failure.kind == Unsupported: UnsupportedFound else: ErrorFound)
  of Stopped:
    flushProgram vm
    print stopReport(vm), vm.opts.style
  if last == Exited and vm.failedCheck.note.len > 0:
    vm.failedCheck.order = orderText(vm.threads.orders)
    print vm.failedCheck, vm.opts.style
  let abandoned = last in {Done, Exited} and reportAbandoned(vm)
  if abandoned: result = endingWith(ErrorFound)
  if tracks(opts.track): endHistory vm, last
  if opts.leaks and not abandoned:
    if last in {Done, Exited}:
      if reportLeaks(vm): result = endingWith(LeaksFound)
    elif stoppedAnywhere(vm, last): discard reportLeaks(vm, stopped = true)
  if opts.hooks and not (vm.family.isChild or vm.test.failed): printTested vm.m.hookChecks, opts.style
  if last in {Done, Exited} and vm.m.noAllocs.len > 0 and not vm.family.isChild: printUnchecked vm
  if opts.laws and last in {Done, Exited} and not vm.family.isChild: printLaws vm.m.laws, opts.style
  if opts.contracts and not opts.weak and last in {Done, Exited} and not vm.family.isChild:
    printContracts vm.m.contracts, opts.style
  if opts.costs and not vm.family.isChild:
    printCosts costs(vm.m.mem), refLines(vm), refParams(vm), vm.refCosts, opts.style
  if opts.growth and not vm.family.isChild: printGrowth vm.growth, opts.style
  if opts.budget and not vm.family.isChild and not writeCosts(note(costs(vm.m.mem), vm.calls, int(vm.steps))):
    writeMessage "lengi: the costs of the run could not be kept\n"
  if opts.coverage != NoLines: noteLines vm.m, withAll = opts.coverage == AllLines and not vm.family.isChild, opts.restart.dir & "/../.."
  if last == Stopped:
    flushPrinted vm.host
    flushFiles()
    if not vm.family.isChild: finish vm.family
    endBy vm.stoppedBy
  if vm.m.faults.on: endFaults vm
  leaveStops vm.signals
  result = endProcess(vm, result)
  if opts.tellsTurns and not vm.family.isChild: print vm.turns, opts.style
  noteSteps vm.threads.plan, vm.steps
  noteSteps vm.threads.orders.plan, vm.steps
  if own != nil: endRun own, result.code, result.finding, vm.m.heapRefused
  endOrder vm.threads.orders, result
  clear vm.threads.races
  freeStacks vm
