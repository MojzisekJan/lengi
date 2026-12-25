## The C functions that only macOS has: its clock, `sysctlbyname` and random bytes. On Linux no program gets
## here, because `cnames.nim` does not know the names there.

import values, memory, code, cnames, transfer, externs

when defined(macosx):
  const
    ENOENT = 2
    ENOMEM = 12

  proc hostGetentropy(buf: pointer; n: int): int32 {.importc: "getentropy", header: "<sys/random.h>".}
  proc hostTimebase(info: pointer): int32 {.importc: "mach_timebase_info", header: "<mach/mach_time.h>".}
  proc hostExecutablePath(buf: pointer; size: ptr uint32): int32 {.
    importc: "_NSGetExecutablePath", header: "<mach-o/dyld.h>".}

  proc timebase(): array[2, uint32] =
    ## Nanoseconds are ticks * [0] / [1].
    result = [1'u32, 1'u32]
    discard hostTimebase(cast[pointer](addr result[0]))

  proc ticksNow(h: Host): int =
    let base = timebase()
    result = int((h.monotonicStart + h.elapsed) div int64(base[0]) * int64(base[1]))

  proc systemValue(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
    ## `sysctlbyname` for the number of processors.
    var name: Buffer = @[]
    result = fetchCString(m, toPointer(a[0]), name)
    if result.failed: return
    var text = ""
    for i in 0 ..< name.len - 1: text.add char(name[i])
    if text notin ["hw.logicalcpu", "hw.ncpu", "hw.activecpu", "hw.physicalcpu"]:
      return failure(Unsupported, "sysctlbyname of " & text)
    if a[3].bits != 0'u64: return failure(Unsupported, "sysctlbyname with a new value")
    if a[2].bits == 0'u64: return
    var room = number(0)
    result = loadScalar(m.mem, toPointer(a[2]), 8, 8, room)
    if result.failed: return
    if not room.init: return failure(UninitUse, "sysctlbyname reads an uninitialised size", a[2].prov)
    var size = 4
    if a[1].bits != 0'u64:
      if room.bits < 4'u64:
        size = 0
        setErrno m, h, ENOMEM
        dest = number(-1)
      else: result = storeScalar(m.mem, toPointer(a[1]), 4, 4, number(Processors))
    if not result.failed: result = storeScalar(m.mem, toPointer(a[2]), 8, 8, number(size))

  proc executablePath(m: Machine; a: Regs; dest: var Scalar): Failure =
    var room = number(0)
    result = loadScalar(m.mem, toPointer(a[1]), 4, 4, room)
    if result.failed: return
    if not room.init: return failure(UninitUse, "_NSGetExecutablePath reads an uninitialised size", a[1].prov)
    var size = min(uint32(room.bits and 0xffffffff'u64), 65536'u32)
    var s = buffer(int(size))
    let code = hostExecutablePath(data(s), addr size)
    dest = number(int(code))
    if code != 0'i32: return storeScalar(m.mem, toPointer(a[1]), 4, 4, number(int(size)))
    var len = 0
    while s[len] != 0'u8: inc len
    result = put(m, toPointer(a[0]), s, len + 1)

  proc macCall*(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
    result = ok()
    case f
    of FnGetentropy:
      let size = cast[int](a[1].bits)
      var s = buffer(max(0, min(size, 257)))
      dest = number(int(hostGetentropy(data(s), size)))
      keepErrno m, h
      if dest.bits == 0'u64: result = put(m, toPointer(a[0]), s, size)
    of FnEnviron: dest = toScalar(m.environ)
    of FnMachTime: dest = number(ticksNow(h))
    of FnMachTimebase:
      let base = timebase()
      result = storeScalar(m.mem, toPointer(a[0]), 4, 4, number(int(base[0])))
      if not result.failed: result = storeScalar(m.mem, toPointer(a[0]) + 4, 4, 4, number(int(base[1])))
    of FnSysctl: result = systemValue(m, h, a, dest)
    of FnExecutablePath: result = executablePath(m, a, dest)
    else: result = misplaced(f)

else:
  proc macCall*(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
    result = misplaced(f)
