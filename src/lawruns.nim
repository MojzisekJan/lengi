## A part of `eval.nim`: runs the procs for `--laws`, see `lawcheck.nim`.
##
## The test runs in a child process of lengi, which puts the saved values into its memory and calls the procs with all
## pairs. Only the answer comes back.

type
  LawAnswer = enum
    LawsKept, LawsBroken, LawsUnknown

proc callLaw(vm: var Vm; id: int32; a, b: array[2, Pointer]; at: int; answer: var int): Outcome =
  ## In the child, which needs no frame of the program any more. `at`: which of the copies of `a` is used.
  const Base = 16
  let q = procPtr(vm.m, id)
  if q.kind != LengProc: return Exited
  vm.frames.len = 0
  if not q.ready:
    prepare vm.m, id
    result = runPending(vm, Base)
    if result != Done: return
  let r = offset(vm.regs, Base)
  clearVariables q, r
  let values = [a[at], b[0]]
  for i in 0 ..< q.sig.params.len:
    var typ = default(Cursor)
    var size = 0
    if parameter(vm.m, q[], i, typ, size): r[i] = toScalar(values[i])
    else:
      let f = loadScalar(vm.m.mem, values[i], 8, 8, r[i])
      if f.failed: return Exited
  if hasAggregates(q):
    vm.failure = takeAggregates(vm, q, r, 0, 0)
    if vm.failure.failed: return Failed
  vm.frames.add Frame(p: q, base: Base, pc: 0, dest: -1'i32)
  result = exec(vm)
  if result == Done:
    if vm.regs[0].init: answer = cast[int](vm.regs[0].bits)
    else: result = Exited

proc callAll(vm: var Vm; id: int32; values: seq[array[2, Pointer]]; dest: var seq[int]): Outcome =
  ## With all pairs.
  result = Done
  if id < 0'i32: return
  for a in values:
    for b in values:
      var answer = 0
      result = callLaw(vm, id, a, b, 0, answer)
      if result != Done: return
      dest.add answer

proc askLaws(vm: var Vm; pool: int; answers: var Answers): Outcome =
  let l = vm.m.laws.pools[pool]
  var shared = initTable[uint64, Pointer]()
  var values: seq[array[2, Pointer]] = @[]
  for v in l.values:
    var places = [nilPointer(), nilPointer()]
    restore vm.m, v, shared, places
    values.add places
  answers = Answers(n: values.len, equal: @[], less: @[], atMost: @[], compare: @[], hashes: @[], again: @[],
                    lenient: not l.own[CompareProc], sorts: l.sorts)
  result = Done
  if l.procs[HashProc] >= 0'i32:
    for at in 0 .. 1:
      for v in values:
        var answer = 0
        result = callLaw(vm, l.procs[HashProc], v, v, at, answer)
        if result != Done: return
        if at == 0: answers.hashes.add answer
        else: answers.again.add answer
  for (kind, list) in [(EqualProc, 0), (LessProc, 1), (AtMostProc, 2), (CompareProc, 3)]:
    result = case list
             of 0: callAll(vm, l.procs[kind], values, answers.equal)
             of 1: callAll(vm, l.procs[kind], values, answers.less)
             of 2: callAll(vm, l.procs[kind], values, answers.atMost)
             else: callAll(vm, l.procs[kind], values, answers.compare)
    if result != Done: return

proc whyNotAsked(vm: Vm; outcome: Outcome; atEnd: bool): string =
  const Ends = "with these values it ends the program"
  if outcome == Failed and vm.failure.msg.endsWith(" _exit"): Ends       # a failed check of the library
  elif outcome == Failed and vm.failure.kind == Unsupported: vm.failure.msg.replace("they call", "it calls")
  elif outcome == Failed and atEnd and vm.failure.kind == UseAfterFree:
    "it uses a variable that is empty at the end of the program"
  elif outcome == Failed: "with these values it ends with " & $vm.failure.kind & ", " & vm.failure.msg
  else: Ends

proc writeAnswer(s: var HookAnswer; b: BrokenLawAt) =
  s.count = 6
  s.freed[0] = ord(b.law)
  for i in 0 .. 2: s.freed[i + 1] = b.values[i]
  for i in 0 .. 1: s.freed[i + 4] = b.results[i]

proc readAnswer(s: HookAnswer; pool: int): BrokenLawAt =
  result = BrokenLawAt(law: Law(s.freed[0]), pool: pool, values: [s.freed[1], s.freed[2], s.freed[3]],
                       results: [s.freed[4], s.freed[5]])

proc testPool(vm: var Vm; pool: int; atEnd: bool): Outcome {.noinline.} =
  ## `Failed` if a law is broken.
  const Steps = 5_000_000'i64
  result = Done
  if vm.test.shared == nil: vm.test.shared = sharedPages()
  let s = vm.test.shared
  if s == nil or vm.signals.used or sharesMemory(vm.host):
    vm.m.laws.pools[pool].skipped = "the program uses signals or shared memory"
    vm.m.laws.pools[pool].closed = true
    return
  s.count = 0
  s.reasonLen = 0
  passStops()
  let pid = hostFork()
  if pid == 0'i32:
    forgetStops()
    vm.test.runs = true
    vm.test.closed = @[]
    vm.watch = false
    inc vm.fixed
    vm.m.heapRoom = -1
    vm.opts.maxSteps = vm.steps + Steps
    setStop vm
    if atEnd: closeGlobals vm.m
    var answers, second = default(Answers)
    var outcome = askLaws(vm, pool, answers)
    if outcome == Done: outcome = askLaws(vm, pool, second)
    var broken = default(BrokenLawAt)
    if outcome != Done: setReason s[], whyNotAsked(vm, outcome, atEnd)
    elif answers.equal != second.equal or answers.less != second.less or answers.atMost != second.atMost or
        answers.compare != second.compare:
      setReason s[], "a second call with the same values gives another answer"
    elif findBroken(answers, broken):
      writeAnswer s[], broken
      hostExitNow int32(ord(LawsBroken))
    else: hostExitNow int32(ord(LawsKept))
    hostExitNow int32(ord(LawsUnknown))
  let status = waitFor(pid)
  if status == 0x100'i32:
    vm.m.laws.found = readAnswer(s[], pool)
    let p = vm.m.procs[vm.m.laws.pools[pool].procs[culprit(vm.m.laws.found)]]
    vm.failure = failure(BrokenLaw, message(vm.m.laws.found, (if p.name.startsWith("`"): "cmp" else: p.name)))
    return Failed
  if status != 0'i32:
    vm.m.laws.pools[pool].skipped = if s.reasonLen > 0: reasonOf(s[]) else: "the test did not end"
    vm.m.laws.pools[pool].closed = true
    vm.m.laws.pools[pool].fresh = 0
  else: endRound vm.m.laws.pools[pool]

proc isSorting(vm: Vm): bool =
  ## A sort, a search or a heap of the library has called the proc that is on top. Other library procs take procs with
  ## the same parameters for another purpose, as `mix` of `std/colors`.
  let i = vm.frames.len - 2
  if i < 0: return false
  let p = vm.frames[i].p
  let pos = p.positions[positionIndex(vm.m, p, callPc(vm.frames[i]))].pos
  result = isLibrary(pos) and (pos.file.endsWith("/algorithm.nim") or pos.file.endsWith("/heapqueue.nim"))

proc userOfLaw(vm: Vm): Site =
  ## The place in the program that led to the call on top.
  var i = vm.frames.len - 2
  while i > 0:
    let p = vm.frames[i].p
    if not p.positions[positionIndex(vm.m, p, callPc(vm.frames[i]))].userInLib: break
    dec i
  i = max(i, 0)
  result = userSite(vm.m, vm.frames[i].p, callPc(vm.frames[i]))

proc testLaws(vm: var Vm; index: int): Outcome {.noinline.} =
  ## At the start of a proc that has to keep laws. Its parameters are in the first registers.
  result = Done
  if vm.test.runs or vm.fixed > 0: return
  let c = vm.m.laws.procs[index]
  if not wantsValues(vm.m.laws.pools[c.pool]): return
  let sorts = c.kind in {LessProc, CompareProc} and isSorting(vm)
  if not c.named and not sorts: return
  if sorts: vm.m.laws.pools[c.pool].sorts = true
  nextSample vm.m.laws.pools[c.pool]
  let top = vm.frames[vm.frames.len-1]
  let r = offset(vm.regs, top.base)
  let site = userOfLaw(vm)
  for i in 0 ..< top.p.sig.params.len:
    addValue vm.m, c.pool, top.p[], i, r[i], site, c.kind == HashProc
  if isFull(vm.m.laws.pools[c.pool]): result = testPool(vm, c.pool, atEnd = false)

proc testLastLaws(vm: var Vm): Outcome =
  ## At the end of the program, with the values that are left.
  result = Done
  for i in 0 ..< vm.m.laws.pools.len:
    if vm.m.laws.pools[i].fresh > 0 and not vm.m.laws.pools[i].closed:
      result = testPool(vm, i, atEnd = true)
      if result != Done: return
