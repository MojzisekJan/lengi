## What `posix_spawn` starts a program with: its attributes and the list of what happens to the descriptors first. lengi
## keeps both itself. The object of the program only gets a number, so a copy of the object works too. The objects of the
## system are made at the start of the program.

import std / tables
import platform, values, memory, cnames, transfer, externs, code

type
  StepKind = enum
    CloseStep, DupStep, OpenStep, FolderStep, FolderOfStep

  Step = object
    kind: StepKind
    fd, other, flags, mode: int32
    path: Buffer

  Attributes = object
    flags: int32
    group: int32
    mask, defaults: uint64           ## one bit for each signal

  Spawns* = object
    attributes: Table[uint64, Attributes]
    steps: Table[uint64, seq[Step]]
    last: uint64                     ## the last number that was given

  HostObject = array[64, uint64]     ## enough for an object of the system or a set of signals

const
  Sign = 0x6c73_0000_0000'u64        ## in every number, so that memory of the program is not taken for one
  AttributesSize = when defined(macosx): 8 else: 336
  StepsSize = when defined(macosx): 8 else: 80
  KnownFlags = when defined(macosx): 0x440f'i32 else: 0xcf'i32   ## without the ones for the scheduler
  BadDescriptor = 9

proc hostAttrInit(a: pointer): int32 {.importc: "posix_spawnattr_init", header: "<spawn.h>".}
proc hostAttrDestroy(a: pointer): int32 {.importc: "posix_spawnattr_destroy", header: "<spawn.h>".}
proc hostSetFlags(a: pointer; flags: int16): int32 {.importc: "posix_spawnattr_setflags", header: "<spawn.h>".}
proc hostSetGroup(a: pointer; group: int32): int32 {.importc: "posix_spawnattr_setpgroup", header: "<spawn.h>".}
proc hostSetMask(a, mask: pointer): int32 {.importc: "posix_spawnattr_setsigmask", header: "<spawn.h>".}
proc hostSetDefaults(a, mask: pointer): int32 {.importc: "posix_spawnattr_setsigdefault", header: "<spawn.h>".}
proc hostInit(s: pointer): int32 {.importc: "posix_spawn_file_actions_init", header: "<spawn.h>".}
proc hostDestroy(s: pointer): int32 {.importc: "posix_spawn_file_actions_destroy", header: "<spawn.h>".}
proc hostAddClose(s: pointer; fd: int32): int32 {.importc: "posix_spawn_file_actions_addclose", header: "<spawn.h>".}
proc hostAddDup(s: pointer; fd, other: int32): int32 {.
  importc: "posix_spawn_file_actions_adddup2", header: "<spawn.h>".}
proc hostAddOpen(s: pointer; fd: int32; path: pointer; flags, mode: int32): int32 {.
  importc: "posix_spawn_file_actions_addopen", header: "<spawn.h>".}
proc hostAddFolder(s, path: pointer): int32 {.importc: "posix_spawn_file_actions_addchdir_np", header: "<spawn.h>".}
proc hostAddFolderOf(s: pointer; fd: int32): int32 {.
  importc: "posix_spawn_file_actions_addfchdir_np", header: "<spawn.h>".}
proc hostSpawn(pid, path, steps, attributes, argv, env: pointer): int32 {.importc: "posix_spawn", header: "<spawn.h>".}
proc hostSpawnp(pid, file, steps, attributes, argv, env: pointer): int32 {.importc: "posix_spawnp", header: "<spawn.h>".}

proc initSpawns*(): Spawns =
  Spawns(attributes: initTable[uint64, Attributes](), steps: initTable[uint64, seq[Step]](), last: 0'u64)

proc mark(s: var Spawns; m: Machine; p: Pointer; size: int; id: var uint64): Failure =
  ## The memory of a new object.
  inc s.last
  id = Sign or s.last
  result = fillBytes(m.mem, p, size, 0'u8)
  if not result.failed: result = storeScalar(m.mem, p, 8, 8, Scalar(bits: id, prov: NoAlloc, init: true))

proc numberOf(m: Machine; f: CFn; p: Pointer; id: var uint64): Failure =
  var s = number(0)
  result = loadScalar(m.mem, p, 8, 8, s)
  id = s.bits
  if not result.failed and not s.init: result = failure(UninitUse, $f & " gets an object that is not initialised", p.prov)

proc unknown(f: CFn; what: string; p: Pointer): Failure =
  failure(BadCall, $f & ": the " & what & " were not initialised or are already destroyed", p.prov)

proc fetchSet(m: Machine; f: CFn; p: Pointer; dest: var uint64): Failure =
  var s = number(0)
  result = loadScalar(m.mem, p, MaskSize, MaskSize, s)
  dest = s.bits
  if not result.failed and not s.init: result = failure(UninitUse, $f & " reads an uninitialised set of signals", p.prov)

proc putSet(m: Machine; p: Pointer; signals: uint64): Failure =
  result = fillBytes(m.mem, p, SignalSetSize, 0'u8)
  if not result.failed:
    result = storeScalar(m.mem, p, MaskSize, MaskSize, Scalar(bits: signals, prov: NoAlloc, init: true))

proc attributeCall(s: var Spawns; m: Machine; f: CFn; a: Regs): Failure =
  let p = toPointer(a[0])
  var id = 0'u64
  if f == FnSpawnAttrInit:
    result = mark(s, m, p, AttributesSize, id)
    if not result.failed: s.attributes[id] = Attributes(flags: 0'i32, group: 0'i32, mask: 0'u64, defaults: 0'u64)
    return
  result = numberOf(m, f, p, id)
  if result.failed: return
  if not s.attributes.hasKey(id): return unknown(f, "attributes", p)
  var x = s.attributes.getOrQuit(id)
  let other = toPointer(a[1])
  case f
  of FnSpawnAttrDestroy:
    s.attributes.del id
    return
  of FnSpawnSetFlags:
    x.flags = int32(int32Of(a[1]) and 0xffff'i32)
    if (x.flags and not KnownFlags) != 0'i32:
      return failure(Unsupported, "posix_spawnattr_setflags with the flags " & $x.flags)
  of FnSpawnGetFlags: return storeScalar(m.mem, other, 2, 2, number(int(x.flags)))
  of FnSpawnSetGroup: x.group = int32Of(a[1])
  of FnSpawnGetGroup: return storeScalar(m.mem, other, 4, 4, number(int(x.group) and 0xffffffff))
  of FnSpawnSetMask: result = fetchSet(m, f, other, x.mask)
  of FnSpawnGetMask: return putSet(m, other, x.mask)
  of FnSpawnSetDefault: result = fetchSet(m, f, other, x.defaults)
  of FnSpawnGetDefault: return putSet(m, other, x.defaults)
  else: return misplaced(f)
  if not result.failed: s.attributes[id] = x

proc stepCall(s: var Spawns; m: Machine; f: CFn; a: Regs; code: var int): Failure =
  let p = toPointer(a[0])
  var id = 0'u64
  if f == FnSpawnInit:
    result = mark(s, m, p, StepsSize, id)
    if not result.failed: s.steps[id] = @[]
    return
  result = numberOf(m, f, p, id)
  if result.failed: return
  if not s.steps.hasKey(id): return unknown(f, "file actions", p)
  if f == FnSpawnDestroy:
    s.steps.del id
    return
  var step = Step(kind: CloseStep, fd: 0'i32, other: 0'i32, flags: 0'i32, mode: 0'i32, path: @[])
  if f != FnSpawnFolder: step.fd = int32Of(a[1])
  case f
  of FnSpawnClose: discard
  of FnSpawnDup:
    step.kind = DupStep
    step.other = int32Of(a[2])
  of FnSpawnOpen:
    step.kind = OpenStep
    step.flags = int32Of(a[3])
    step.mode = int32Of(a[4])
    result = fetchCString(m, toPointer(a[2]), step.path)
  of FnSpawnFolder:
    step.kind = FolderStep
    result = fetchCString(m, toPointer(a[1]), step.path)
  of FnSpawnFolderOf: step.kind = FolderOfStep
  else: return misplaced(f)
  if result.failed: return
  if step.fd < 0'i32 or step.other < 0'i32: code = BadDescriptor
  else:
    var steps = s.steps.getOrDefault(id, @[])
    steps.add step
    s.steps[id] = steps

proc spawnObjectCall*(s: var Spawns; m: Machine; f: CFn; a: Regs; code: var int): Failure =
  if f <= FnSpawnGetDefault: attributeCall(s, m, f, a) else: stepCall(s, m, f, a, code)

proc addTo(host: pointer; step: var Step): int32 =
  case step.kind
  of CloseStep: hostAddClose(host, step.fd)
  of DupStep: hostAddDup(host, step.fd, step.other)
  of OpenStep: hostAddOpen(host, step.fd, data(step.path), step.flags, step.mode)
  of FolderStep: hostAddFolder(host, data(step.path))
  of FolderOfStep: hostAddFolderOf(host, step.fd)

proc spawn*(s: Spawns; m: Machine; f: CFn; steps, attributes: Pointer; path: var Buffer; argv, env: pointer;
            pid: var int32; code: var int): Failure =
  ## `code` gets the number of the error, 0 for none.
  var hostSteps, hostAttributes, signals = default(HostObject)
  var wanted: seq[Step] = @[]
  var x = Attributes(flags: 0'i32, group: 0'i32, mask: 0'u64, defaults: 0'u64)
  var id = 0'u64
  result = ok()
  if steps.address != 0'u64:
    result = numberOf(m, f, steps, id)
    if result.failed: return
    if not s.steps.hasKey(id): return unknown(f, "file actions", steps)
    wanted = s.steps.getOrDefault(id, @[])
  if attributes.address != 0'u64:
    result = numberOf(m, f, attributes, id)
    if result.failed: return
    if not s.attributes.hasKey(id): return unknown(f, "attributes", attributes)
    x = s.attributes.getOrQuit(id)
  let toSteps = cast[pointer](addr hostSteps)
  let toAttributes = cast[pointer](addr hostAttributes)
  let toSignals = cast[pointer](addr signals)
  if hostInit(toSteps) != 0'i32 or hostAttrInit(toAttributes) != 0'i32:
    return failure(Unsupported, "no memory for " & $f)
  discard hostSetFlags(toAttributes, cast[int16](uint16(x.flags)))
  discard hostSetGroup(toAttributes, x.group)
  signals[0] = x.mask
  discard hostSetMask(toAttributes, toSignals)
  signals[0] = x.defaults
  discard hostSetDefaults(toAttributes, toSignals)
  var problem = 0'i32
  for i in 0 ..< wanted.len:
    if problem == 0'i32: problem = addTo(toSteps, wanted[i])
  if problem == 0'i32:
    let toPid = cast[pointer](addr pid)
    problem = if f == FnSpawnp: hostSpawnp(toPid, data(path), toSteps, toAttributes, argv, env)
              else: hostSpawn(toPid, data(path), toSteps, toAttributes, argv, env)
  discard hostDestroy(toSteps)
  discard hostAttrDestroy(toAttributes)
  code = int(problem)

proc signalSetCall*(m: Machine; f: CFn; a: Regs; dest: var Scalar; problem: var bool): Failure =
  ## `problem` is true for a signal that does not exist.
  const
    Signals = when defined(macosx): 32 else: 64
    Hidden = when defined(macosx): 0'u64 else: 0x1_8000_0000'u64    # 32 and 33, which glibc keeps for itself
  let p = toPointer(a[0])
  dest = number(0)
  problem = false
  if f == FnSigEmptySet: return putSet(m, p, 0'u64)
  if f == FnSigFillSet: return putSet(m, p, when defined(macosx): 0xffff_ffff'u64 else: not Hidden)
  let signal = int(int32Of(a[1]))
  let isHidden = signal in 32 .. 33 and Hidden != 0'u64 and f != FnSigIsMember
  if signal < 1 or signal > Signals or isHidden:
    problem = true
    dest = number(-1)
    return ok()
  var signals = 0'u64
  result = fetchSet(m, f, p, signals)
  if result.failed: return
  let bit = 1'u64 shl uint64(signal - 1)
  case f
  of FnSigAddSet: signals = signals or bit
  of FnSigDelSet: signals = signals and not bit
  of FnSigIsMember:
    dest = number(if (signals and bit) != 0'u64: 1 else: 0)
    return
  else: return misplaced(f)
  result = storeScalar(m.mem, p, MaskSize, MaskSize, Scalar(bits: signals, prov: NoAlloc, init: true))
