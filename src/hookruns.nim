## A part of `eval.nim`: runs the hooks for `--hooks`, see `hookcheck.nim`.
##
## The program is about to destroy a value. For each order a child process of lengi calls the hooks with this value and
## with new variables, and only its answer comes back. If the hooks fail there, the same order runs once more in this
## process. Then the error is like any other one, and the program ends with a report.

proc hostFork(): int32 {.importc: "fork", header: "<unistd.h>".}
proc hostWait(pid: int32; status: var int32; options: int32): int32 {.importc: "waitpid", header: "<sys/wait.h>".}
proc hostExitNow(code: int32) {.importc: "_exit", header: "<unistd.h>".}

proc testCall(vm: var Vm; fn: CCall; a: Regs; dest: var Scalar): Failure =
  ## A C function that a hook calls in a test. What it prints goes nowhere, and a descriptor is only noted as closed.
  let f = CFn(fn.id)
  dest = number(0)
  result = ok()
  if f == FnWrite and a[0].init and a[0].bits in 1'u64 .. 2'u64: dest = a[2]
  elif f == FnClose and a[0].init:
    if a[0].bits in vm.test.closed:
      result = failure(BrokenHook, "the file descriptor " & $int32Of(a[0]) & " is closed a second time")
    vm.test.closed.add a[0].bits
  else: result = failure(Unsupported, "they call the C function " & $f)

proc callHook(vm: var Vm; id: int32; args: array[2, Pointer]; n: int; dest: Pointer): Outcome =
  let q = procPtr(vm.m, id)
  let base = freeRegister(vm)
  if q.kind != LengProc or q.sig.params.len != n: return Exited
  if not q.ready:
    result = makeReady(vm, id, base + n + 1)
    if result != Done: return
  for i in 0 ..< n: vm.regs[base + i] = toScalar(args[i])
  vm.regs[base + n] = toScalar(dest)
  let pc = vm.frames[vm.frames.len-1].pc - 1
  let f = enter(vm, q, base, pc, -1'i32)
  if f.failed: return stop(vm, pc, f)
  result = exec(vm)

proc ownBlocks(vm: var Vm; x: Pointer; size: int): seq[AllocId] =
  ## The heap blocks that the value leads to, the nearest first.
  const Most = 1000
  result = @[]
  var seen = noneSeen(vm.m.mem)
  for at in countup(0, size - 8, 8):
    var v = unset()
    if loadScalar(vm.m.mem, x + at, 8, 1, v).failed or not v.init: continue
    let id = settled(vm.m.mem, toPointer(v)).prov
    if blockNumber(vm.m.mem, id) > 0 and isAlive(vm.m.mem, id) and not seen[int(id)]:
      seen[int(id)] = true
      result.add id
  var i = 0
  var found = noneSeen(vm.m.mem)
  while i < result.len and result.len < Most:
    for id in references(vm.m.mem, result[i], found):
      if blockNumber(vm.m.mem, id) > 0 and not seen[int(id)]:
        seen[int(id)] = true
        result.add id
    inc i

proc isFreedAlone(s: HookAnswer; number: int): bool =
  result = false
  for i in 0 ..< s.count:
    if s.freed[i] == number: return true

proc isKept(vm: Vm; id: AllocId; number: int): bool =
  ## The block is still there, but `=destroy` alone would have freed it.
  isAlive(vm.m.mem, id) and blockNumber(vm.m.mem, id) == number and isFreedAlone(vm.test.shared[], number)

proc wrongEnd(vm: var Vm; blame: int32; id: AllocId; msg: string): Outcome =
  ## The hooks did nothing undefined, but the result is wrong.
  vm.test.blamed = blame
  vm.failure = failure(BrokenHook, msg, id)
  result = Failed

proc lostBlock(vm: var Vm; vars: array[Var, Pointer]; size, first: int; own: seq[(AllocId, int)]): AllocId =
  ## A block that no variable leads to when all values are destroyed: a new one, or one of `x` that `=destroy(x)` alone
  ## would have freed.
  result = NoAlloc
  var kept, made = false
  for (id, number) in own:
    if isKept(vm, id, number): kept = true
  if vm.m.mem.heapBlocks > first: made = true
  if not (kept or made): return
  for v in vars: discard fillBytes(vm.m.mem, v, size, 0'u8)
  var roots: seq[Pointer] = @[]
  for i in 0 ..< vm.m.globalIds.len: roots.add vm.m.globalIds[i]
  for i in 0 ..< vm.threads.list.len:
    for k in 0 ..< vm.threads.list[i].tls.len: roots.add vm.threads.list[i].tls[k]
  # An old block can still be in a register that nobody reads again. It is freed without the test, so only the
  # variables that live on can be a reason to keep it.
  if kept:
    for id in leaks(vm.m.mem, roots):
      for (old, number) in own:
        if id == old and isKept(vm, id, number): return id
  if made:
    addRoots vm.frames, vm.regs, false, roots
    for i in 0 ..< vm.threads.list.len:
      if i != vm.threads.current and not isEnded(vm.threads, i):
        addRoots vm.stacks[i].frames, vm.stacks[i].regs, false, roots
    for id in leaks(vm.m.mem, roots):
      if blockNumber(vm.m.mem, id) > first: return id

proc notNothing(vm: var Vm; closed: int; own: seq[(AllocId, int)]): string =
  ## What `=destroy(a)` did right after `=wasMoved(a)`, "" if it is not wrong.
  result = ""
  if vm.test.closed.len > closed: return "closes the file descriptor " & $int32Of(number(int(vm.test.closed[closed])))
  for (id, number) in own:
    if not isAlive(vm.m.mem, id): return "releases " & title(vm.m.mem, id) & " of x"

proc runOrder(vm: var Vm; t: HookedType; order: seq[HookCall]; x: Pointer): Outcome =
  ## `Failed` with a `failure`, or `Exited` if a hook ended the program.
  let size = t.size
  let site = userSite(vm.m, vm.frames[vm.test.depth-1].p, 0)
  let pos = sitePos(vm.m.mem, site)
  var vars: array[Var, Pointer] = [x, x, x]
  for v in [VarA, VarB]:
    vars[v] = allocate(vm.m.mem, size, t.align, StackVar, newSite(vm.m.mem, $v, pos))
    let f = copyBytes(vm.m.mem, vars[v], x, size)
    if f.failed: return Exited
  let first = vm.m.mem.heapBlocks
  var own: seq[(AllocId, int)] = @[]
  for id in ownBlocks(vm, x, size): own.add (id, blockNumber(vm.m.mem, id))
  var last = order[0]
  for s in order:
    let id = t.hooks[s.op]
    if id < 0'i32: return Exited
    let before = vm.m.mem.heapBlocks
    let closed = vm.test.closed.len
    vm.test.step = text(s)
    result = case s.op
             of DestroyOp, WasMovedOp: callHook(vm, id, [vars[s.dest], vars[s.dest]], 1, nilPointer())
             of DupOp: callHook(vm, id, [vars[s.src], vars[s.src]], 1, vars[s.dest])
             of CopyOp, SinkOp: callHook(vm, id, [vars[s.dest], vars[s.src]], 2, nilPointer())
    if result != Done: return
    if s.op == DestroyOp and last.op == WasMovedOp and s.dest == last.dest:
      let what = notNothing(vm, closed, own)
      if what.len > 0:
        let v = $s.dest
        return wrongEnd(vm, t.hooks[WasMovedOp], NoAlloc, "=destroy(" & v & ") " & what & " after =wasMoved(" & v & ")")
    last = s
    if s.op == CopyOp and s.dest == s.src and vm.m.mem.heapBlocks == before:
      for (old, number) in own:
        if not isAlive(vm.m.mem, old) and isFreedAlone(vm.test.shared[], number):
          return wrongEnd(vm, id, old, "=copy(x, x) frees " & title(vm.m.mem, old) & " of x and makes no new one")
  if order.len == 1:    # what `=destroy` alone does
    let s = vm.test.shared
    for (id, number) in own:
      if not isAlive(vm.m.mem, id) and s.count < s.freed.len:
        s.freed[s.count] = number
        inc s.count
    if vm.test.closed.len > 0 and s.count < s.freed.len:
      s.freed[s.count] = -1     # no block has this number
      inc s.count
    return Done
  let lost = lostBlock(vm, vars, size, first, own)
  if lost != NoAlloc:
    var blame = t.hooks[DestroyOp]
    for s in order:
      if s.op in {DupOp, CopyOp, SinkOp}: blame = t.hooks[s.op]
    return wrongEnd(vm, blame, lost, title(vm.m.mem, lost) & " is not freed when all values are destroyed")
  result = Done

proc beginTest(vm: var Vm; order: seq[HookCall]) =
  const Steps = 200_000'i64
  vm.test.runs = true
  vm.test.closed = @[]
  vm.test.depth = vm.frames.len
  vm.test.order = text(order)
  vm.watch = false
  inc vm.fixed
  vm.m.heapRoom = -1
  vm.opts.maxSteps = vm.steps + Steps
  setStop vm

type
  Answer = enum
    HooksFit, HooksWrong, HooksUnknown

proc whyUnclear(vm: Vm; outcome: Outcome): string =
  let last = "in " & vm.test.step & " "
  if outcome == Failed: last & vm.failure.msg
  else: last & "the program ended itself"

proc waitFor(pid: int32): int32 =
  ## The status of the child, -1 without one.
  result = -1'i32
  if pid <= 0'i32: return
  passTo pid
  var status = 0'i32
  if hostWait(pid, status, 0'i32) >= 0'i32: result = status
  passTo 0'i32

proc inChild(vm: var Vm; t: HookedType; order: seq[HookCall]; x: Pointer): Answer =
  passStops()
  let pid = hostFork()
  if pid == 0'i32:
    forgetStops()
    beginTest vm, order
    let outcome = runOrder(vm, t, order, x)
    var answer = HooksFit
    if outcome != Done:
      answer = if outcome == Failed and showsWrongHook(vm.failure.kind): HooksWrong else: HooksUnknown
      setReason vm.test.shared[], whyUnclear(vm, outcome)
    hostExitNow int32(ord(answer))
  result = case waitFor(pid)
           of 0'i32: HooksFit
           of 0x100'i32: HooksWrong
           else: HooksUnknown

proc isEmpty(vm: var Vm; x: Pointer; size: int): bool =
  ## All bytes are 0, so there is nothing to test.
  result = true
  for at in 0 ..< size:
    var v = unset()
    if loadScalar(vm.m.mem, x + at, 1, 1, v).failed: return
    if v.init and v.bits != 0'u64: return false

proc testHooks(vm: var Vm; index: int; value: Scalar): Outcome {.noinline.} =
  ## At the start of `=destroy(value)`.
  result = Done
  if vm.test.runs or vm.fixed > 0 or not value.init: return
  let x = toPointer(value)
  let size = vm.m.hookChecks.types[index].size
  if isEmpty(vm, x, size) or not wantsTest(vm.m.hookChecks.types[index]): return
  let t = vm.m.hookChecks.types[index]
  if vm.test.shared == nil: vm.test.shared = sharedPages()
  let s = vm.test.shared
  if s == nil or vm.signals.used or sharesMemory(vm.host) or isConst(vm.m.mem, x):
    vm.m.hookChecks.types[index].skipped = "the program uses signals or shared memory, or the value is a constant"
    return
  s.count = 0
  s.reasonLen = 0
  if inChild(vm, t, @[HookCall(op: DestroyOp, dest: VarX, src: VarX)], x) != HooksFit:
    vm.m.hookChecks.types[index].skipped = reasonOf(s[])   # an error comes without the test too
    return
  if s.count > 0: inc vm.m.hookChecks.types[index].useful
  for order in orders(t):
    case inChild(vm, t, order, x)
    of HooksFit: discard
    of HooksUnknown: vm.m.hookChecks.types[index].skipped = reasonOf(s[])
    of HooksWrong:
      beginTest vm, order
      vm.test.value = x
      result = runOrder(vm, t, order, x)
      if result == Done: result = Exited      # cannot happen, the child did the same
      vm.test.runs = false
      vm.test.failed = true
      dec vm.fixed
      return

proc isInHook(vm: Vm; i: int): bool =
  ## Or in the library.
  let p = vm.frames[i].p
  p.name.startsWith("=") or p.spots[positionIndex(vm.m, p, callPc(vm.frames[i]))].userInLib

proc isParam(vm: Vm; p: ProcPtr; declared: SrcPos): bool =
  ## A small object is copied to the parameter of `=destroy`, whose name says nothing about the program.
  result = false
  for list in [p.aggParams, p.borrowed]:
    for a in list:
      let pos = sitePos(vm.m.mem, a.site)
      if pos.line == declared.line and pos.col == declared.col and pos.file == declared.file: return true

proc describeTest(vm: Vm; r: var Report) =
  ## The error happened in a test. The calls around the test stay out of the report.
  let depth = vm.test.depth
  if vm.failure.kind != BrokenHook: r.msg = $vm.failure.kind & ": " & r.msg
  r.kind = BrokenHook
  r.hookOrder = vm.test.order
  if r.stack.len > vm.frames.len - depth: r.stack.shrink vm.frames.len - depth
  r.omitted = 0
  r.heapBlock = 0
  r.place = ""
  if r.stack.len == 0:
    let p = vm.m.procs[vm.test.blamed]
    r.stack.add Place(pos: posOf(vm.m.prog, p.decl), inlinedFrom: noPos(), procName: p.name)
  var i = depth - 2
  while i > 0 and isInHook(vm, i): dec i
  let f = vm.frames[max(i, 0)]
  r.valuePos = f.p.positions[positionIndex(vm.m, f.p, callPc(f))].userPos
  # The compiler gives the end of a scope the position of its start, so the variable tells more.
  let (name, pos) = variableOf(vm.m.mem, vm.test.value)
  if not isParam(vm, vm.frames[depth-1].p, pos) and (pos.line != r.valuePos.line or pos.file != r.valuePos.file):
    r.valueName = name
    r.valueDeclared = pos
