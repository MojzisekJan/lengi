## The C functions a program may call. Everything that is not here is reported as unsupported.
##
## Pointers are simulated, so buffers are copied into host memory for the call and back.

import std / [strutils, tables, syncio]
import platform, arglists, values, memory, mapped, code, cnames, messages, transfer, cmath, arithmetic, printf, faults, wide

type
  FileId = object
    device, inode: uint64

  MappingKind = enum
    PrivateMapping,      ## only kept if it is longer than its file
    ReadOnlyMapping,     ## shared
    WritableMapping      ## shared. The file gets the bytes at `munmap` or at the end

  Mapping = object
    ## Of a file.
    kind: MappingKind
    fd: int32            ## -1 for a read-only one that is no longer than its file
    file: FileId
    offset, size: int
    address: Pointer

  HandleKind* = enum
    OpenFile = "FILE", OpenFolder = "DIR", OpenConverter = "converter"

  Handle* = object
    ## What the C library has behind a block of the program.
    kind*: HandleKind
    at*: nil pointer

  Host* = object
    ## What the C library keeps for the program.
    exited*: bool
    atOnce*: bool          ## `_exit`, which does not run `atExit`
    terminal: int8         ## stdout is one: 1, it is none: 0, not asked yet: -1
    exitCode*: int
    atExit*: seq[Scalar]
    errno*: Pointer
    elapsed*: int64            ## nanoseconds since the start, counted by eval
    processorTime*, threadTime*: int64   ## the same without waiting, of all threads and of the running one
    processors*: uint64        ## the set the process may use, one bit each
    realStart*, monotonicStart*: int64   ## nanoseconds of the two clocks
    mappings: seq[Mapping]
    sharesPages: bool      ## MAP_SHARED without a file, only a child process could tell
    files*: Table[int32, Handle]           ## by the number of the block
    own: Table[string, Pointer]          ## places that belong to the C library, such as the text of `strerror`
    printed: Buffer            ## by `printf`, not written yet
    buffering*: int32          ## of `printf`, as in `setvbuf`
    printError*: bool          ## what `ferror` says about stdout
    programName*: string       ## for `getprogname`
    libraryError*: string      ## for `dlerror`, "" for none
    variables: Pointer         ## the list that `environ` got from `setenv`, which has room at its end
    site*: Site                ## of the call, for new heap blocks

const
  Processors* = 4      ## what the program sees, so that a thread pool has more than one worker
  EINVAL* = 22
  EINTR* = 4           ## a signal ended the wait
  StatSize = 144
  MapShared = 1
  MapFixed = when defined(macosx): 0x10 else: 0x100010     ## also `MAP_FIXED_NOREPLACE`
  ProtWrite = 2

  FullyBuffered = 0'i32   ## for `setvbuf`
  LineBuffered* = 1'i32
  Unbuffered* = 2'i32

const ENOMEM = 12
const EDOM = 33
const EACCES = 13

proc hostWrite(fd: int32; buf: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc hostRead(fd: int32; buf: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
proc hostPread(fd: int32; buf: pointer; n, off: int): int {.importc: "pread", header: "<unistd.h>".}
proc hostPwrite(fd: int32; buf: pointer; n, off: int): int {.importc: "pwrite", header: "<unistd.h>".}
proc hostOpen(path: pointer; flags, mode: int32): int32 {.importc: "open", header: "<fcntl.h>".}
proc hostClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}
proc hostLseek(fd: int32; off: int; whence: int32): int {.importc: "lseek", header: "<unistd.h>".}
proc hostUnlink(path: pointer): int32 {.importc: "unlink", header: "<unistd.h>".}
proc hostIsatty(fd: int32): int32 {.importc: "isatty", header: "<unistd.h>".}
proc hostFstat(fd: int32; buf: pointer): int32 {.importc: "fstat", header: "<sys/stat.h>".}
proc hostStat(path, buf: pointer): int32 {.importc: "stat", header: "<sys/stat.h>".}
proc hostLstat(path, buf: pointer): int32 {.importc: "lstat", header: "<sys/stat.h>".}
proc hostMkdir(path: pointer; mode: uint32): int32 {.importc: "mkdir", header: "<sys/stat.h>".}
proc hostRmdir(path: pointer): int32 {.importc: "rmdir", header: "<unistd.h>".}
proc hostGetcwd(buf: pointer; size: uint): nil pointer {.importc: "getcwd", header: "<unistd.h>".}
proc hostChdir(path: pointer): int32 {.importc: "chdir", header: "<unistd.h>".}
proc hostDup(fd: int32): int32 {.importc: "dup", header: "<unistd.h>".}
proc hostRemove(path: pointer): int32 {.importc: "remove", header: "<stdio.h>".}
proc hostReadlink(path, buf: pointer; n: int): int {.importc: "readlink", header: "<unistd.h>".}
proc hostSetenv(name, value: pointer; overwrite: int32): int32 {.importc: "setenv", header: "<stdlib.h>".}
proc hostUnsetenv(name: pointer): int32 {.importc: "unsetenv", header: "<stdlib.h>".}
proc hostRename(a, b: pointer): int32 {.importc: "rename", header: "<stdio.h>".}
proc hostAccess(path: pointer; mode: int32): int32 {.importc: "access", header: "<unistd.h>".}
proc hostFtruncate(fd: int32; n: int): int32 {.importc: "ftruncate", header: "<unistd.h>".}
proc hostFsync(fd: int32): int32 {.importc: "fsync", header: "<unistd.h>".}
proc hostDup2(fd, copy: int32): int32 {.importc: "dup2", header: "<unistd.h>".}
proc hostFileChmod(fd: int32; mode: uint32): int32 {.importc: "fchmod", header: "<sys/stat.h>".}
proc hostFlock(fd, operation: int32): int32 {.importc: "flock", header: "<sys/file.h>".}
proc hostIoctl(fd: int32; request: uint; arg: pointer): int32 {.importc: "ioctl", header: "<sys/ioctl.h>".}
proc hostChmod(path: pointer; mode: uint32): int32 {.importc: "chmod", header: "<sys/stat.h>".}
proc hostSymlink(target, path: pointer): int32 {.importc: "symlink", header: "<unistd.h>".}
proc hostLink(old, path: pointer): int32 {.importc: "link", header: "<unistd.h>".}
proc hostMkstemp(path: pointer): int32 {.importc: "mkstemp", header: "<stdlib.h>".}
proc hostGetuid(): uint32 {.importc: "getuid", header: "<unistd.h>".}
proc hostGeteuid(): uint32 {.importc: "geteuid", header: "<unistd.h>".}
proc hostGetgid(): uint32 {.importc: "getgid", header: "<unistd.h>".}
proc hostGetegid(): uint32 {.importc: "getegid", header: "<unistd.h>".}
proc hostRealpath(path, buf: pointer): unchecked pointer {.importc: "realpath", header: "<stdlib.h>".}
proc hostMkdtemp(path: pointer): unchecked pointer {.importc: "mkdtemp", header: "<stdlib.h>".}
proc hostTruncate(path: pointer; n: int): int32 {.importc: "truncate", header: "<unistd.h>".}
proc hostRand(): int32 {.importc: "rand", header: "<stdlib.h>".}
proc hostSrand(seed: uint32) {.importc: "srand", header: "<stdlib.h>".}
proc hostRandom(): int {.importc: "random", header: "<stdlib.h>".}
proc hostSrandom(seed: uint32) {.importc: "srandom", header: "<stdlib.h>".}
proc hostRandR(state: ptr uint32): int32 {.importc: "rand_r", header: "<stdlib.h>".}
proc hostAbort() {.importc: "abort", header: "<stdlib.h>".}
proc hostGetpid(): int32 {.importc: "getpid", header: "<unistd.h>".}
proc hostGetppid(): int32 {.importc: "getppid", header: "<unistd.h>".}
proc hostSysconf(name: int32): int {.importc: "sysconf", header: "<unistd.h>".}
proc hostFcntl(fd, command: int32; arg: int): int32 {.importc: "fcntl", header: "<fcntl.h>".}
proc hostClockGettime(clock: int32; ts: pointer): int32 {.importc: "clock_gettime", header: "<time.h>".}

proc clockNow*(clock: int32): int64 =
  var ts: array[2, int64] = [0'i64, 0'i64]
  discard hostClockGettime(clock, cast[pointer](addr ts[0]))
  result = ts[0] * 1_000_000_000'i64 + ts[1]

proc initHost*(): Host =
  Host(exited: false, atOnce: false, terminal: -1'i8, exitCode: 0, atExit: @[], errno: nilPointer(),
       elapsed: 0'i64, processorTime: 0'i64, threadTime: 0'i64, processors: (1'u64 shl Processors) - 1'u64,
       realStart: clockNow(0'i32),
       monotonicStart: clockNow(MonotonicClock), mappings: @[],
       files: initTable[int32, Handle](), own: initTable[string, Pointer](), printed: @[],
       buffering: FullyBuffered, printError: false, programName: "", libraryError: "",
       variables: nilPointer(), site: NoSite)

proc errnoPlace(m: Machine; h: var Host): Pointer =
  if h.errno.prov == NoAlloc:
    h.errno = allocate(m.mem, 4, 4, Global, newSite(m.mem, "errno", noPos()))
    discard fillBytes(m.mem, h.errno, 4, 0'u8)
  result = h.errno

proc clearErrno*() = hostErrno()[] = 0'i32
  ## Before a call of the host, for `keepErrno`.

proc keepErrno*(m: Machine; h: var Host) =
  ## After a call of the host. A call that succeeds leaves the `errno` of the program alone.
  if hostErrno()[] == 0'i32: return
  let e = errnoPlace(m, h)
  discard storeScalar(m.mem, e, 4, 4, number(int(hostErrno()[])))

proc setErrno*(m: Machine; h: var Host; code: int) =
  let e = errnoPlace(m, h)
  discard storeScalar(m.mem, e, 4, 4, number(code))

proc ownPlace*(m: Machine; h: var Host; name: string; size: int): Pointer =
  ## Memory that belongs to the C library. The next call uses it again.
  result = h.own.getOrDefault(name, nilPointer())
  if result.address == 0'u64:
    result = allocate(m.mem, size, 16, Global, newSite(m.mem, name, noPos()))
    discard fillBytes(m.mem, result, size, 0'u8)
    h.own[name] = result

proc isOwn*(h: Host; p: Pointer): bool =
  ## The C library takes care of its memory itself, some of it exists once for each thread.
  result = false
  for place in values(h.own):
    if place.prov == p.prov: return true

proc ownText*(m: Machine; h: var Host; f: CFn; code: int32; text: unchecked cstring; dest: var Scalar): Failure =
  ## The text for an error code. Those for other codes stay as they are.
  const Room = 256
  let s = $cast[cstring](text)
  var bytes = buffer(Room)
  for i in 0 ..< min(s.len, Room - 1): bytes[i] = uint8(ord(s[i]))
  let p = ownPlace(m, h, $f & " of " & $code, Room)
  dest = toScalar(p)
  result = put(m, p, bytes, Room)

proc putTime*(m: Machine; p: Pointer; nano: int64): Failure =
  result = storeScalar(m.mem, p, 8, 8, number(int(nano div 1_000_000_000'i64)))
  if not result.failed: result = storeScalar(m.mem, p + 8, 8, 8, number(int(nano mod 1_000_000_000'i64)))
  touch m, p, 16, true

proc cGetpid*(): int32 = hostGetpid()

proc currentFolder(): string =
  var s = buffer(4096)
  result = ""
  if hostGetcwd(data(s), 4096'u) == nil: return
  result = textOf(s)

proc fileSize(fd: int32): int =
  var s = buffer(StatSize)
  result = if hostFstat(fd, data(s)) == 0'i32: cast[ptr int](addr s[SizeInStat])[] else: 0

proc fileId(fd: int32): FileId =
  ## The same for all descriptors of a file.
  var s = buffer(StatSize)
  result = FileId(device: 0'u64, inode: 0'u64)
  if hostFstat(fd, data(s)) == 0'i32:
    let device = cast[ptr uint64](addr s[0])[]
    result.device = when defined(macosx): device and 0xffffffff'u64 else: device      # the mode comes next there
    result.inode = cast[ptr uint64](addr s[8])[]

proc fileNumber*(fd: int32): uint64 =
  ## The same for all descriptors of a pipe or a regular file, 0 for anything else. The two ends of a connection have
  ## nothing in common that `fstat` tells, and neither have the ends of a pipe on macOS.
  result = 0'u64
  when not defined(macosx):
    const
      ModeInStat = 24
      Pipe = 0o010000'u32
      File = 0o100000'u32
    var s = buffer(StatSize)
    if hostFstat(fd, data(s)) != 0'i32: return
    let kind = cast[ptr uint32](addr s[ModeInStat])[] and 0o170000'u32
    if kind == Pipe or kind == File:
      result = 0xcbf29ce484222325'u64
      for i in 0 ..< 16: result = (result xor uint64(s[i])) * 0x100000001b3'u64      # device and inode

proc refusal(m: Machine; h: var Host; fd: int32; isFile: bool; flags: int; prot: uint64): bool =
  ## The system maps a file only for what its descriptor may do.
  const
    ModeMask = 3
    ReadOnly = 0
    WriteOnly = 1
    GetFlags = 3'i32
  result = (flags and 3) == 0        # neither shared nor private
  if result: setErrno m, h, EINVAL
  if result or not isFile: return
  let status = int(hostFcntl(fd, GetFlags, 0))
  if status < 0:
    keepErrno m, h
    return true
  let mode = status and ModeMask
  let writes = (flags and MapShared) != 0 and (prot and uint64(ProtWrite)) != 0'u64
  result = mode == WriteOnly or writes and mode == ReadOnly
  if result: setErrno m, h, EACCES

proc mapMemory(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  let size = cast[int](a[1].bits)
  let flags = int(a[3].bits and 0xffffffff'u64)
  let isFile = (flags and MapAnonymous) == 0
  let fd = visible(int32Of(a[4]))
  let offset = cast[int](a[5].bits)
  var content: Buffer = @[]
  var got = 0
  dest = number(-1)
  result = ok()
  if (flags and MapFixed) != 0: return failure(Unsupported, "mmap with MAP_FIXED")
  let badOffset = isFile and offset mod PageSize != 0
  if size <= 0 or badOffset:
    setErrno m, h, (if size == 0 or badOffset: EINVAL else: ENOMEM)
    return
  if refusal(m, h, fd, isFile, flags, a[2].bits): return
  if isFile:
    let most = max(1, min(size, fileSize(fd) - offset))   # the first read finds a wrong descriptor
    content = buffer(most)
    while got < most:
      let n = hostPread(fd, cast[pointer](addr content[got]), most - got, offset + got)
      if n < 0:
        keepErrno m, h
        return
      if n == 0: break
      got += n
  let p = allocate(m.mem, size, PageSize, Global, h.site)
  if p.address == 0'u64:
    setErrno m, h, ENOMEM
    return
  markMapping m.mem, p
  dest = toScalar(p)
  if not isFile and (flags and MapShared) != 0: h.sharesPages = true
  if (a[2].bits and 0xffffffff'u64) != 0'u64: result = fillBytes(m.mem, p, size, 0'u8)   # else nothing can be read
  if not result.failed and got > 0: result = put(m, p, content, got)
  let isWritable = (a[2].bits and uint64(ProtWrite)) != 0'u64
  if not isWritable: freeze(m.mem, p)
  if not isFile: return
  let kind = if (flags and MapShared) == 0: PrivateMapping elif isWritable: WritableMapping else: ReadOnlyMapping
  let isLong = usableSize(fd, offset) < size
  if kind == PrivateMapping and not isLong: return
  # the program may close its descriptor before it unmaps
  let own = if isLong or kind == WritableMapping: highFile(hostDup(fd)) else: -1'i32
  h.mappings.add Mapping(kind: kind, fd: own, file: fileId(fd), offset: offset, size: size, address: p)
  if isLong and own >= 0'i32: limitMapping m.mem, MappedFile(id: p.prov, fd: own, offset: offset)

proc showWritten(m: Machine; h: Host; fd: int32; at: int; s: Buffer; n: int) =
  ## The shared mappings of a file get what the program writes to it, at the place `at` or, if that is negative, just before
  ## the position of the descriptor. The writes of a `FILE` do not come here.
  const FromHere = 1'i32
  let file = fileId(fd)
  var at = at
  for map in h.mappings:
    if map.kind == PrivateMapping or map.file.inode != file.inode or map.file.device != file.device: continue
    if at < 0: at = hostLseek(fd, 0, FromHere) - n
    let first = max(at, map.offset)
    let last = min(at + n, map.offset + map.size)
    if first < last: setContent m.mem, map.address, first - map.offset, s, first - at, last - first

proc showCut(m: Machine; h: Host; fd: int32; size: int) =
  ## The same for a file that got shorter. It has zeros there when it grows again.
  for map in h.mappings:
    let start = max(size, map.offset)
    let n = map.offset + map.size - start
    if n > 0: showWritten m, h, fd, start, buffer(n), n

proc writeBack(m: Machine; map: Mapping): Failure =
  ## A mapping can be larger than its file, which keeps its size.
  result = ok()
  let size = min(map.size, fileSize(map.fd) - map.offset)
  if size <= 0: return
  var s: Buffer = @[]
  result = fetch(m, map.address, size, s)
  if not result.failed: discard hostPwrite(map.fd, data(s), size, map.offset)

proc finish(m: Machine; map: Mapping): Failure =
  result = if map.kind == WritableMapping: writeBack(m, map) else: ok()
  if result.failed: return
  forgetFile m.mem, map.address.prov
  if map.fd >= 0'i32: discard hostClose(map.fd)

proc syncMemory(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  ## `msync`. All of a mapping is written, which is always allowed.
  result = ok()
  if a[0].bits mod uint64(PageSize) != 0'u64:
    setErrno m, h, EINVAL
    dest = number(-1)
    return
  for map in h.mappings:
    if a[0].bits - map.address.address < uint64(map.size):
      return if map.kind == WritableMapping: writeBack(m, map) else: ok()
  if checkRead(m.mem, toPointer(a[0]), 1, 1).failed:
    setErrno m, h, ENOMEM
    dest = number(-1)

proc sharesMemory*(h: Host): bool =
  result = h.sharesPages
  for map in h.mappings:
    if map.kind == WritableMapping: result = true

proc writeMappings*(m: Machine; h: var Host): Failure =
  ## At the end of the program.
  result = ok()
  while h.mappings.len > 0:
    result = finish(m, h.mappings.pop())
    if result.failed: return

proc unmapMemory(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  let p = toPointer(a[0])
  if a[1].bits == 0'u64:
    setErrno m, h, EINVAL
    dest = number(-1)
    return ok()
  var whole = 0
  result = blockSize(m.mem, p, whole, Global)
  if result.failed:
    var x = number(0)
    let isPage = p.address mod uint64(PageSize) == 0'u64
    if result.kind == InvalidFree and isPage and not loadScalar(m.mem, p, 1, 1, x).failed:
      result = failure(Unsupported, "munmap of a part of a mapping")
    return
  const Page = uint64(PageSize)
  if (a[1].bits + Page - 1'u64) div Page != (uint64(whole) + Page - 1'u64) div Page:
    return failure(Unsupported, "munmap of a part of a mapping")
  for i in 0 ..< h.mappings.len:
    if h.mappings[i].address.address == p.address:
      result = finish(m, h.mappings[i])
      h.mappings.del i
      break
  if not result.failed: result = release(m.mem, p, Global, h.site)

proc inLibrary(m: Machine; site: Site): bool =
  ## An allocation whose place is in the standard library: a module of it starts, or one of its threads runs. Every
  ## program has these, so they are not counted and never fail on purpose.
  let i = int(int32(site))
  while m.faults.fromStart.len <= i: m.faults.fromStart.add 0'i8
  if m.faults.fromStart[i] == 0'i8:
    m.faults.fromStart[i] = if libraryPart(sitePos(m.mem, site).file) >= 0: 1'i8 else: 2'i8
  result = m.faults.fromStart[i] == 1'i8

proc heapAlloc*(m: Machine; size: int; zero: bool; site: Site; dest: var Scalar; align = 16): Failure =
  const RealLimit = 1 shl 40   ## the compiled program gets nil only for blocks beyond anything the machine has
  if m.heapRoom >= 0:
    dest = number(0)
    if m.faults.armed:
      m.faults.armed = false
      if not inLibrary(m, site) and fails(m.faults, FailAlloc):
        if m.faults.allocs.failed == 1: m.faults.allocs.site = int32(site)
        return ok()
    if size > m.heapRoom:
      m.heapRefused = true
      return ok()
    m.heapRoom -= size
  let p = allocate(m.mem, size, align, HeapBlock, site)
  dest = toScalar(p)
  if p.address == 0'u64 and size > 0 and size < RealLimit:
    return failure(Unsupported, "a block of " & $size & " bytes, there is not enough memory for the checks")
  result = ok()
  if zero and size > 0 and p.address != 0'u64: result = fillBytes(m.mem, p, size, 0'u8)

proc heapFree*(m: Machine; p: Pointer; site: Site): Failure =
  var size = 0
  if m.heapRoom >= 0 and not blockSize(m.mem, p, size).failed: m.heapRoom += size
  result = release(m.mem, p, HeapBlock, site)

proc heapRealloc*(m: Machine; p: Pointer; size: int; site: Site; dest: var Scalar; orFree = false): Failure =
  ## As in mimalloc, 0 bytes give an empty block and not nil. With `orFree` they release the block and give nil.
  if orFree and size == 0:
    dest = number(0)
    return if p.address == 0'u64: ok() else: heapFree(m, p, site)
  if p.address == 0'u64: return heapAlloc(m, size, false, site, dest)
  var old = 0
  result = blockSize(m.mem, p, old)
  if result.failed: return
  noteChanged m.mem, settled(m.mem, p).prov
  result = heapAlloc(m, size, false, site, dest)
  let q = toPointer(dest)
  if result.failed or q.address == 0'u64: return
  if min(old, size) > 0:
    result = copyBytes(m.mem, q, p, min(old, size))
    if result.failed: return
    countCopy m.mem, site, q, min(old, size)
  result = heapFree(m, p, site)

proc blockFor*(m: Machine; h: var Host; size: int; zero: bool; dest: var Scalar): Failure =
  ## A block that a C function gives to the program. It can be nil, then `errno` says that there is no room.
  result = heapAlloc(m, size, zero, h.site, dest)
  if not result.failed and dest.bits == 0'u64: setErrno m, h, ENOMEM

proc heapSize*(m: Machine; p: Pointer; dest: var Scalar): Failure =
  var n = 0
  result = ok()
  if p.address != 0'u64: result = blockSize(m.mem, p, n)
  dest = number(n)

proc clearedAlloc(m: Machine; n, size: uint64; site: Site; dest: var Scalar): Failure =
  ## `calloc`, which gives nil when the product does not fit.
  if size != 0'u64 and n > uint64(high(int)) div size:
    dest = number(0)
    result = ok()
  else: result = heapAlloc(m, int(n * size), true, site, dest)

proc isPowerOfTwo(x: uint64): bool = x != 0'u64 and (x and (x - 1'u64)) == 0'u64

proc alignedAlloc(m: Machine; align, size: uint64; site: Site; dest: var Scalar): Failure =
  const Largest = 1'u64 shl 40   ## more than any machine has
  if not isPowerOfTwo(align): return failure(BadCall, "the alignment " & $align & " is no power of two")
  dest = number(0)
  if align > Largest: return ok()
  result = heapAlloc(m, cast[int](size), false, site, dest, max(int(align), 16))

proc heapCall(m: Machine; f: CFn; a: Regs; site: Site; dest: var Scalar): Failure =
  case f
  of FnMalloc, FnMiMalloc: result = heapAlloc(m, cast[int](a[0].bits), false, site, dest)
  of FnCalloc, FnMiCalloc: result = clearedAlloc(m, a[0].bits, a[1].bits, site, dest)
  of FnRealloc, FnMiRealloc:
    let p = toPointer(a[0])
    if ReallocFrees and f == FnRealloc and p.address != 0'u64 and a[1].bits == 0'u64:
      result = heapFree(m, p, site)
    else: result = heapRealloc(m, p, cast[int](a[1].bits), site, dest)
  of FnAlignedAlloc: result = alignedAlloc(m, a[0].bits, a[1].bits, site, dest)
  of FnMemalign:
    var p = number(0)
    if a[1].bits < 8'u64 or not isPowerOfTwo(a[1].bits):
      dest = number(EINVAL)
      return ok()
    result = alignedAlloc(m, a[1].bits, a[2].bits, site, p)
    if p.bits == 0'u64 and a[2].bits != 0'u64: dest = number(ENOMEM)
    elif not result.failed:
      result = storeScalar(m.mem, toPointer(a[0]), 8, 8, p)
      touch m, toPointer(a[0]), 8, true
  of FnMiSize: result = heapSize(m, toPointer(a[0]), dest)
  of FnFree, FnMiFree: result = if a[0].bits == 0'u64: ok() else: heapFree(m, toPointer(a[0]), site)
  else: result = misplaced(f)

proc compareBytes(m: Machine; p, q: Pointer; n: int; dest: var Scalar): Failure =
  ## As memcmp. All bytes have to be readable, also those behind the first difference.
  result = checkRead(m.mem, p, n)
  if not result.failed: result = checkRead(m.mem, q, n)
  let p = unbound(m.mem, p)
  let q = unbound(m.mem, q)
  var x = number(0)
  var y = number(0)
  var done = 0
  while done < n and not result.failed:
    let part = min(8, n - done)
    result = readPart(m, p + done, part, x)
    if not result.failed: result = readPart(m, q + done, part, y)
    if x.bits != y.bits and dest.bits == 0'u64 and not result.failed:
      let diff = x.bits xor y.bits
      let lowest = diff and (0'u64 - diff)
      # the lowest byte that differs decides
      var mask = 0xff'u64
      while (lowest and mask) == 0'u64: mask = mask shl 8
      dest = number(if (x.bits and mask) < (y.bits and mask): -1 else: 1)
    done += part

proc blockCall(m: Machine; f: CFn; a: Regs; dest: var Scalar): Failure =
  let n = cast[int](a[2].bits)
  let p = toPointer(a[0])
  let q = toPointer(a[1])
  dest = a[0]
  result = ok()
  if f in {FnMemcpy, FnMemmove}: touch m, q, n, false
  if f in {FnMemcpy, FnMemmove, FnMemset}: touch m, p, n, true
  case f
  of FnMemcpy:
    if n != 0:
      let d = p.address - q.address
      let e = q.address - p.address
      result = copyBytes(m.mem, p, q, n)
      if not result.failed and d != 0'u64 and (d < uint64(n) or e < uint64(n)):
        result = failure(Overlap, "memcpy of " & $n & " bytes to a place that is " &
                         $abs(cast[int64](p.address - q.address)) & " bytes away", p.prov)
  of FnMemmove:
    if n != 0: result = copyBytes(m.mem, p, q, n)
  of FnMemset:
    if n != 0: result = fillBytes(m.mem, p, n, uint8(a[1].bits and 0xff'u64))
  of FnMemcmp:
    dest = number(0)
    if n != 0: result = compareBytes(m, p, q, n, dest)
  of FnMemchr:
    # It reads the bytes in order and stops at the first match, so what follows may be missing.
    dest = number(0)
    for i in 0 ..< limit(a[2]):
      var x = unset()
      result = readPart(m, p + i, 1, x)
      if result.failed: return
      if x.bits == (a[1].bits and 0xff'u64):
        dest = toScalar(p + i)
        break
  else: result = misplaced(f)

proc bitCall(f: CFn; x: uint64; dest: var Scalar): Failure =
  ## The bit functions that GCC has built in.
  let size = if f == FnBswap16: 2 elif f in {FnPopcount, FnClz, FnCtz, FnFfs, FnParity, FnBswap32}: 4 else: 8
  let v = canonical(x, -size)
  if v == 0'u64 and f in {FnClz, FnClzll, FnCtz, FnCtzll}:
    return failure(BadCall, $f & " of 0 has no defined result")
  result = ok()
  case f
  of FnPopcount, FnPopcountll: dest = number(popCount(v))
  of FnClz, FnClzll: dest = number(leadingZeros(v, size * 8))
  of FnCtz, FnCtzll: dest = number(trailingZeros(v, size * 8))
  of FnParity, FnParityll: dest = number(popCount(v) and 1)
  of FnFfs, FnFfsll: dest = number(if v == 0'u64: 0 else: trailingZeros(v, size * 8) + 1)
  of FnBswap16, FnBswap32, FnBswap64: dest = Scalar(bits: swapBytes(v, size), prov: NoAlloc, init: true)
  else: result = misplaced(f)

proc absCall(f: CFn; x: Scalar; dest: var Scalar): Failure =
  let v = if f == FnAbs: int(int32Of(x)) else: cast[int](x.bits)
  let lowest = if f == FnAbs: int(low(int32)) else: low(int)
  if v == lowest: return failure(BadCall, $f & " of the lowest value has no defined result")
  dest = number(if v < 0: -v else: v)
  result = ok()

proc divCall(m: Machine; f: CFn; a: Regs): Failure =
  ## `div_t` has the quotient first, in glibc and on macOS.
  result = checkArgs(f, a, 2)
  if result.failed: return
  let size = if f == FnDiv: 4 else: 8
  let x = if f == FnDiv: int(int32Of(a[0])) else: cast[int](a[0].bits)
  let y = if f == FnDiv: int(int32Of(a[1])) else: cast[int](a[1].bits)
  if y == 0: return failure(DivByZero, "division by zero in the C function " & $f)
  if y == -1 and x == (if f == FnDiv: int(low(int32)) else: low(int)):
    return failure(BadCall, $f & " of the lowest value by -1 has no defined result")
  let dest = toPointer(a[2])
  touch m, dest, 2 * size, true
  result = storeScalar(m.mem, dest, size, size, number(x div y))
  if not result.failed: result = storeScalar(m.mem, dest + size, size, size, number(x mod y))

proc floatClass(bits: uint64; exponentBits, fractionBits: int): int =
  let highest = (1'u64 shl uint64(exponentBits)) - 1'u64
  let exponent = (bits shr uint64(fractionBits)) and highest
  let fraction = bits and ((1'u64 shl uint64(fractionBits)) - 1'u64)
  if exponent == highest: result = if fraction == 0'u64: FpInfinite else: FpNan
  elif exponent == 0'u64: result = if fraction == 0'u64: FpZero else: FpSubnormal
  else: result = FpNormal

proc ioctlCall(m: Machine; fd: int32; a: Regs; dest: var int): Failure =
  ## The requests that only read something about a terminal or a file, and the two for close-on-exec.
  if CloseOnExec.find(a[1].bits) >= 0:
    dest = int(hostIoctl(fd, uint(a[1].bits), cast[pointer](0)))
    return ok()
  let size = case a[1].bits
             of TerminalSettings: TerminalSize
             of WindowSize: 8
             of BytesToRead: 4
             else: 0
  if size == 0: return failure(Unsupported, "ioctl with the request " & $a[1].bits)
  var s = buffer(size)
  dest = int(hostIoctl(fd, uint(a[1].bits), data(s)))
  result = if dest == 0: put(m, toPointer(a[2]), s, size) else: ok()

proc readCall(m: Machine; fd: int32; f: CFn; a: Regs; dest: var int): Failure =
  # an eventfd refuses fewer than 8 bytes, so a buffer that is too small would only give an error of the system
  let wanted = cast[int](a[2].bits)
  let n = max(roomAt(m, toPointer(a[1]), wanted), min(wanted, PageSize))
  var s = buffer(n)
  dest = case f
         of FnRead: hostRead(fd, data(s), n)
         of FnPread: hostPread(fd, data(s), n, cast[int](a[3].bits))
         else: hostGetdents(fd, data(s), n)
  result = if dest > 0: put(m, toPointer(a[1]), s, dest) else: ok()

proc appends(fd: int32): bool =
  ## On Linux `pwrite` writes to the end of a file that was opened with `O_APPEND`, whatever its argument is.
  when defined(macosx): result = false
  else:
    const
      GetFlags = 3'i32
      Append = 0x400'i32
    result = (hostFcntl(fd, GetFlags, 0) and Append) != 0'i32

proc writeCall(m: Machine; h: Host; fd: int32; f: CFn; a: Regs; dest: var int): Failure =
  let n = cast[int](a[2].bits)
  var s: Buffer = @[]
  result = fetch(m, toPointer(a[1]), n, s)
  if not result.failed:
    dest = if f == FnWrite: hostWrite(fd, data(s), n) else: hostPwrite(fd, data(s), n, cast[int](a[3].bits))
    if dest <= 0: return
    noteOutput fd, s[dest - 1]
    if h.mappings.len > 0:
      let at = if f == FnWrite: -1 elif appends(fd): fileSize(fd) - dest else: cast[int](a[3].bits)
      showWritten m, h, fd, at, s, dest

proc partsCall(m: Machine; h: var Host; fd: int32; f: CFn; a: Regs; dest: var int): Failure =
  ## `readv` and `writev`.
  var parts: seq[IoPart] = @[]
  var s: Buffer = @[]
  dest = -1
  if a[2].bits > MaxParts:
    setErrno m, h, EINVAL
    return ok()
  result = loadParts(m, toPointer(a[1]), int(a[2].bits), parts)
  if result.failed: return
  if f == FnWritev:
    result = gather(m, parts, s)
    if not result.failed: dest = hostWrite(fd, data(s), s.len - 1)
    if dest > 0:
      noteOutput fd, s[dest - 1]
      if h.mappings.len > 0: showWritten m, h, fd, -1, s, dest
  else:
    for i in 0 ..< parts.len: parts[i].size = roomAt(m, parts[i].place, parts[i].size)
    s = buffer(total(parts))
    dest = hostRead(fd, data(s), s.len - 1)
    if dest > 0: result = scatter(m, parts, s, dest)

proc statCall(m: Machine; f: CFn; a: Regs; path: var Buffer; dest: var int): Failure =
  ## `path` is not used by fstat.
  var s = buffer(StatSize)
  dest = int(case f
             of FnStat: hostStat(data(path), data(s))
             of FnLstat: hostLstat(data(path), data(s))
             else: hostFstat(visible(int32Of(a[0])), data(s)))
  result = if dest == 0: put(m, toPointer(a[1]), s, StatSize) else: ok()

proc fileCall(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  let fd = visible(int32Of(a[0]))
  var r = 0
  result = ok()
  case f
  of FnRead, FnPread, FnGetdents: result = readCall(m, fd, f, a, r)
  of FnWrite, FnPwrite: result = writeCall(m, h, fd, f, a, r)
  of FnReadv, FnWritev: result = partsCall(m, h, fd, f, a, r)
  of FnFstat:
    var none: Buffer = buffer(0)
    result = statCall(m, f, a, none, r)
  of FnIoctl: result = ioctlCall(m, fd, a, r)
  of FnFallocate: r = int(hostFallocate(fd, int32(a[1].bits and 0xff'u64), cast[int](a[2].bits), cast[int](a[3].bits)))
  of FnFtruncate:
    let size = cast[int](a[1].bits)
    let isShorter = h.mappings.len > 0 and size < fileSize(fd)
    r = int(hostFtruncate(fd, size))
    if isShorter and r == 0: showCut m, h, fd, size
  of FnFsync: r = int(hostFsync(fd))
  of FnClose: r = int(hostClose(fd))
  of FnLseek: r = hostLseek(fd, cast[int](a[1].bits), int32(a[2].bits))
  of FnIsatty: r = int(hostIsatty(fd))
  of FnDup: r = int(hostDup(fd))
  of FnDup2:
    makeRoom int32Of(a[1])
    r = int(hostDup2(fd, int32Of(a[1])))
  of FnFileChmod: r = int(hostFileChmod(fd, uint32(a[1].bits and 0xffff'u64)))
  of FnFlock: r = int(hostFlock(fd, int32Of(a[1])))
  else: result = misplaced(f)
  if result.failed: return
  keepErrno m, h
  dest = number(r)

proc openHandle*(m: Machine; h: Host; f: CFn; p: Pointer; size: int; kind: HandleKind; dest: var nil pointer): Failure =
  ## The `FILE` or `DIR` of the host behind a block of the program. The error of a closed one is the one of its
  ## released block.
  var whole = 0
  result = checkRead(m.mem, p, size)
  if not result.failed: result = blockSize(m.mem, p, whole)
  if result.failed: return
  let handle = h.files.getOrDefault(int32(p.prov), Handle(kind: kind, at: nil))
  dest = if handle.kind == kind: handle.at else: nil
  if dest == nil: result = failure(BadCall, $f & " of a pointer that is no open " & $kind, p.prov)

proc checkNoHandle(m: Machine; h: Host; f: CFn; p: Pointer): Failure =
  ## The C library goes on to use an open `FILE`, so only `fclose` may free its block.
  result = ok()
  if h.files.len == 0 or p.address == 0'u64: return
  let owner = settled(m.mem, p).prov
  if owner != NoAlloc and h.files.hasKey(int32(owner)):
    let handle = h.files.getOrDefault(int32(owner), Handle(kind: OpenFile, at: nil))
    result = failure(InvalidFree, $f & " of an open " & $handle.kind, p.prov)

proc cStrings*(m: Machine; list: seq[string]): Pointer =
  ## An array of C strings that ends with nil.
  result = allocate(m.mem, (list.len + 1) * 8, 8, Global, newSite(m.mem, "argument list", noPos()))
  var q = result
  for s in list:
    let t = allocate(m.mem, s.len + 1, 1, Global, newSite(m.mem, "argument", noPos()))
    for i in 0 .. s.len:
      let ch = if i < s.len: ord(s[i]) else: 0
      discard storeScalar(m.mem, t + i, 1, 1, number(ch))
    discard storeScalar(m.mem, q, 8, 8, toScalar(t))
    q = q + 8
  discard storeScalar(m.mem, q, 8, 8, number(0))

proc environment(): seq[string] =
  result = @[]
  let list = hostEnvironment()
  var i = 0
  while list != nil and list[i] != nil:
    result.add $cast[cstring](list[i])
    inc i

proc nextVariable(m: Machine; place: var Scalar; name: Buffer; entry: var Scalar): Failure =
  ## The next entry `name=...` in the list from `place` on, or its end, where `entry` is nil. `name` ends with the `=`.
  var text: Buffer = @[]
  entry = number(0)
  result = ok()
  while place.bits != 0'u64:
    result = loadScalar(m.mem, toPointer(place), 8, 8, entry)
    if result.failed or entry.bits == 0'u64: return
    result = fetchText(m, toPointer(entry), name.len, text)
    if result.failed or text == name: return
    place = toScalar(toPointer(place) + 8)

proc variable(m: Machine; name: Pointer; dest: var Scalar): Failure =
  ## `getenv`: looks into the list of the program.
  var wanted: Buffer = @[]
  var list = number(0)
  var entry = number(0)
  result = fetchText(m, name, high(int), wanted)
  wanted.add uint8(ord('='))
  if not result.failed: result = loadScalar(m.mem, m.environ, 8, 8, list)
  if not result.failed: result = nextVariable(m, list, wanted, entry)
  if not result.failed and entry.bits != 0'u64: dest = toScalar(toPointer(entry) + wanted.len)

proc withoutZero(text: Buffer): Buffer =
  result = text
  discard result.pop()

proc addVariable(m: Machine; h: var Host; entry: Pointer): Failure =
  ## At the end of the list. One without room is copied to a longer one, the old one stays as it is.
  const Spare = 16
  var list = number(0)
  var x = number(0)
  result = loadScalar(m.mem, m.environ, 8, 8, list)
  var count = 0
  while list.bits != 0'u64 and not result.failed:
    result = loadScalar(m.mem, toPointer(list) + 8 * count, 8, 8, x)
    if x.bits == 0'u64: break
    inc count
  if result.failed: return
  var base, size = 0'u64
  bounds m.mem, h.variables.prov, base, size
  var to = toPointer(list)
  if to.prov != h.variables.prov or to.prov == NoAlloc or to.address + uint64(8 * (count + 2)) > base + size:
    to = allocate(m.mem, 8 * (count + 2 + Spare), 8, Global, newSite(m.mem, "argument list", noPos()))
    if count > 0: result = copyBytes(m.mem, to, toPointer(list), 8 * count)
    h.variables = to
  if not result.failed: result = storeScalar(m.mem, to + 8 * count, 8, 8, toScalar(entry))
  if not result.failed: result = storeScalar(m.mem, to + 8 * (count + 1), 8, 8, number(0))
  if not result.failed: result = storeScalar(m.mem, m.environ, 8, 8, toScalar(to))

proc setVariable(m: Machine; h: var Host; name, value: Buffer; overwrite: bool): Failure =
  ## In the list of the program. Both texts end with a zero.
  var wanted = withoutZero(name)
  wanted.add uint8(ord('='))
  var place = number(0)
  var entry = number(0)
  result = loadScalar(m.mem, m.environ, 8, 8, place)
  if not result.failed: result = nextVariable(m, place, wanted, entry)
  if result.failed or entry.bits != 0'u64 and not overwrite: return
  var text = wanted
  for c in value: text.add c
  let p = allocate(m.mem, text.len, 1, Global, newSite(m.mem, "argument", noPos()))
  result = put(m, p, text, text.len)
  if result.failed: return
  result = if entry.bits != 0'u64: storeScalar(m.mem, toPointer(place), 8, 8, toScalar(p)) else: addVariable(m, h, p)

proc dropVariable(m: Machine; name: Buffer): Failure =
  ## The entries behind it move up. There may be several with this name.
  var wanted = withoutZero(name)
  wanted.add uint8(ord('='))
  var place = number(0)
  var entry = number(0)
  result = loadScalar(m.mem, m.environ, 8, 8, place)
  while not result.failed:
    result = nextVariable(m, place, wanted, entry)
    if result.failed or entry.bits == 0'u64: return
    var p = toPointer(place)
    while entry.bits != 0'u64 and not result.failed:
      result = loadScalar(m.mem, p + 8, 8, 8, entry)
      if not result.failed: result = storeScalar(m.mem, p, 8, 8, entry)
      p = p + 8

var ownEntries: seq[Buffer] = @[]     ## what the list of the host points to since `adoptEnvironment`
var ownList: seq[pointer] = @[]

proc adoptEnvironment*(m: Machine): Failure =
  ## The host gets the list of the program, which can have set `environ` itself. A new process inherits it as it is, also a
  ## name that is there twice, and the search for a program uses its `PATH`.
  var list = number(0)
  var entry = number(0)
  var entries: seq[string] = @[]
  var texts: seq[Buffer] = @[]
  result = loadScalar(m.mem, m.environ, 8, 8, list)
  while not result.failed and list.bits != 0'u64:
    result = loadScalar(m.mem, toPointer(list), 8, 8, entry)
    if result.failed: return
    if not entry.init: return failure(UninitUse, "an entry of environ has no value", toPointer(list).prov)
    if entry.bits == 0'u64: break
    var text: Buffer = @[]
    result = fetchText(m, toPointer(entry), high(int), text)
    var s = ""
    for c in text: s.add char(c)
    entries.add s
    text.add 0'u8
    texts.add text
    list = toScalar(toPointer(list) + 8)
  if result.failed or entries == environment(): return
  var pointers: seq[pointer] = @[]
  for i in 0 ..< texts.len: pointers.add data(texts[i])
  pointers.add cast[pointer](0)
  {.cast(assumeSync).}:
    setHostEnvironment cast[EnvironmentList](addr pointers[0])
    ownEntries = ensureMove(texts)
    ownList = ensureMove(pointers)

proc fillEnviron*(m: Machine): Pointer =
  ## The list for the C variable `environ` at the start.
  result = cStrings(m, environment())
  discard storeScalar(m.mem, m.environ, 8, 8, toScalar(result))

proc currentFolder(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  ## `getcwd`. The C library allocates the block if the program gives none.
  let anySize = a[0].bits == 0'u64 and a[1].bits == 0'u64
  let size = if anySize: PathMax else: int(min(a[1].bits, uint64(PathMax)))
  var s = buffer(size)
  let p = hostGetcwd(data(s), uint(size))
  keepErrno m, h
  if p == nil: return ok()
  var len = 0
  while s[len] != 0'u8: inc len
  dest = a[0]
  if a[0].bits == 0'u64:
    result = blockFor(m, h, (if anySize: len + 1 else: size), false, dest)
    if result.failed or dest.bits == 0'u64: return
  result = put(m, toPointer(dest), s, len + 1)

proc wholePath(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  ## `realpath`
  var path: Buffer = @[]
  var s = buffer(PathMax)
  result = fetchCString(m, toPointer(a[0]), path)
  if result.failed: return
  let p = hostRealpath(data(path), data(s))
  keepErrno m, h
  if p == nil: return
  let size = s.find(0'u8) + 1
  dest = a[1]
  if a[1].bits == 0'u64:
    result = blockFor(m, h, size, false, dest)
    if result.failed or dest.bits == 0'u64: return
  result = put(m, toPointer(dest), s, size)

proc linkTarget(m: Machine; path: var Buffer; a: Regs; dest: var int): Failure =
  let size = max(0, min(cast[int](a[2].bits), PathMax))
  var s = buffer(size)
  dest = hostReadlink(data(path), data(s), size)
  result = if dest > 0: put(m, toPointer(a[1]), s, dest) else: ok()

proc twoPaths(m: Machine; h: var Host; f: CFn; path: var Buffer; a: Regs; dest: var int): Failure =
  ## The calls with a second string.
  var other: Buffer = @[]
  result = fetchCString(m, toPointer(a[1]), other)
  if result.failed: return
  case f
  of FnRename: dest = int(hostRename(data(path), data(other)))
  of FnSymlink: dest = int(hostSymlink(data(path), data(other)))
  of FnLink: dest = int(hostLink(data(path), data(other)))
  of FnSetenv:
    dest = int(hostSetenv(data(path), data(other), int32Of(a[2])))
    if dest == 0: result = setVariable(m, h, path, other, int32Of(a[2]) != 0'i32)
  else: result = misplaced(f)

proc opensMemory*(fd: int32): bool =
  ## `/proc/self/mem` or the one of another process, also through a link. A program would find lengi at its addresses.
  result = false
  when defined(linux):
    if fd < 0'i32: return
    const Longest = 64
    var name = "/proc/self/fd/" & $fd
    var target = buffer(Longest)
    let n = hostReadlink(cast[pointer](name.toCString), data(target), Longest)
    if n < 0: clearErrno()
    var text = ""
    for i in 0 ..< n: text.add char(target[i])
    result = text.startsWith("/proc/") and text.endsWith("/mem")

proc memoryFailure*(f: CFn): Failure = failure(Unsupported, $f & " of the memory of a process in /proc")

proc pathCall(m: Machine; h: var Host; f: CFn; a: Regs; n: int; dest: var Scalar): Failure =
  ## The calls whose first argument is a string.
  var path: Buffer = @[]
  var r = 0
  result = fetchCString(m, toPointer(a[0]), path)
  if result.failed: return
  case f
  of FnOpen:
    let mode = if n > 2: int32(a[2].bits and 0xffff'u64) else: 0'i32
    let fd = hostOpen(data(path), int32(a[1].bits and 0x7fffffff'u64), mode)
    if opensMemory(fd):
      discard hostClose(fd)
      return memoryFailure(f)
    r = int(fd)
  of FnUnlink: r = int(hostUnlink(data(path)))
  of FnRemove: r = int(hostRemove(data(path)))
  of FnRmdir: r = int(hostRmdir(data(path)))
  of FnChdir:
    keepFolder currentFolder()
    r = int(hostChdir(data(path)))
  of FnUnsetenv:
    r = int(hostUnsetenv(data(path)))
    if r == 0: result = dropVariable(m, path)
  of FnMkdir: r = int(hostMkdir(data(path), uint32(a[1].bits and 0xffff'u64)))
  of FnChmod: r = int(hostChmod(data(path), uint32(a[1].bits and 0xffff'u64)))
  of FnAccess: r = int(hostAccess(data(path), int32(a[1].bits and 0xff'u64)))
  of FnMkstemp:   # replaces the X in the path, if there are any
    let old = path
    r = int(hostMkstemp(data(path)))
    if path != old: result = put(m, toPointer(a[0]), path, path.len)
  of FnMkdtemp:
    if hostMkdtemp(data(path)) != nil:
      result = put(m, toPointer(a[0]), path, path.len)
      r = cast[int](a[0].bits)
  of FnTruncate: r = int(hostTruncate(data(path), cast[int](a[1].bits)))
  of FnReadlink: result = linkTarget(m, path, a, r)
  of FnStat, FnLstat: result = statCall(m, f, a, path, r)
  of FnRename, FnSymlink, FnLink, FnSetenv: result = twoPaths(m, h, f, path, a, r)
  else: result = misplaced(f)
  if result.failed: return
  keepErrno m, h
  dest = if f == FnMkdtemp and r != 0: a[0] else: number(r)

proc flushPrinted*(h: var Host): bool {.discardable.} =
  ## The output of `printf` waits in a buffer of the C library, as in the compiled program. False if some of it is lost.
  var done = 0
  while done < h.printed.len:
    let n = hostWrite(1'i32, cast[pointer](addr h.printed[done]), h.printed.len - done)
    if n < 0 and hostErrno()[] == int32(EINTR): continue
    if n <= 0:
      h.printError = true
      break
    done += n
  if done > 0: noteOutput 1'i32, h.printed[done - 1]
  result = done == h.printed.len
  h.printed = @[]

proc onTerminal(h: var Host): bool =
  ## Asked at the first output only, as the C library does it.
  if h.terminal < 0'i8: h.terminal = int8(ord(hostIsatty(1'i32) != 0'i32))
  result = h.terminal != 0'i8

proc sendPrinted(m: Machine; h: var Host; ends: bool): bool =
  ## Gives the buffer to the system if it `ends` there or is full. False if the call has found out that its output, or
  ## some before it, cannot be written.
  const BufferSize = 4096
  result = true
  if ends or h.printed.len >= BufferSize or onTerminal(h):
    let old = h.printError
    h.printError = false
    flushPrinted h
    result = not h.printError
    if not result: keepErrno m, h
    h.printError = h.printError or old

proc putText*(m: Machine; h: var Host; text: Buffer; isFlushed = false): bool =
  for c in text: h.printed.add c
  let ends = h.buffering == Unbuffered or h.buffering == LineBuffered and text.find(uint8('\n')) >= 0
  result = sendPrinted(m, h, isFlushed or ends)

proc putByte*(m: Machine; h: var Host; value: Scalar; dest: var Scalar) =
  ## `putchar`, and `fputc` to `stdout`.
  let c = uint8(value.bits and 0xff'u64)
  h.printed.add c
  let ends = h.buffering == Unbuffered or h.buffering == LineBuffered and c == uint8('\n')
  dest = number(if sendPrinted(m, h, ends): int(c) else: -1)

proc overlaps(p: Pointer; size: int; texts: seq[Span]): bool =
  result = false
  for t in texts:
    if p.address - t.place.address < uint64(t.size) or t.place.address - p.address < uint64(size):
      result = result or t.size > 0

proc printCall(m: Machine; h: var Host; f: CFn; a: Regs; n: int; dest: var Scalar): Failure =
  var text: Buffer = @[]
  var texts: seq[Span] = @[]
  case f
  of FnPuts:
    result = fetchText(m, toPointer(a[0]), high(int), text)
    text.add uint8('\n')
  of FnPrintf: result = format(m, toPointer(a[0]), a, 1, n, text)
  of FnDprintf, FnSprintf: result = format(m, toPointer(a[1]), a, 2, n, text, texts)
  of FnSnprintf: result = format(m, toPointer(a[2]), a, 3, n, text, texts)
  else: result = ok()
  if result.failed: return
  dest = number(text.len)
  case f
  of FnDprintf:
    let fd = visible(int32Of(a[0]))
    if text.len > 0: dest = number(hostWrite(fd, cast[pointer](addr text[0]), text.len))
    keepErrno m, h
  of FnSprintf, FnSnprintf:
    let room = if f == FnSprintf: high(int) else: cast[int](a[1].bits)
    if room > 0:
      while text.len >= room: discard text.pop()
      text.add 0'u8
      let to = toPointer(a[0])
      if overlaps(to, text.len, texts):
        return failure(Overlap, $f & " to a place that overlaps its format or a string for %s", to.prov)
      result = put(m, to, text, text.len)
  else:
    if f == FnFflush: dest = number(0)
    if not putText(m, h, text, f == FnFflush): dest = number(-1)

proc exitWith(h: var Host; code: uint64) =
  h.exited = true
  h.exitCode = int(code and 0xff'u64)

proc randomBytes(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  let size = roomAt(m, toPointer(a[0]), cast[int](a[1].bits))
  var s = buffer(size)
  let r = hostGetrandom(data(s), size, uint32(a[2].bits and 0xffffffff'u64))
  result = if r > 0: put(m, toPointer(a[0]), s, r) else: ok()
  keepErrno m, h
  dest = number(r)

proc wideCall(m: Machine; a: Regs; dest: var Scalar): Failure =
  result = ok()
  let op = int(a[0].bits and 0xff'u64)
  let isKnown = a[1].init and a[2].init and a[3].init and a[4].init
  let left = Wide(low: a[1].bits, high: a[2].bits)
  let right = Wide(low: a[3].bits, high: a[4].bits)
  let isSigned = (a[5].bits and 1'u64) != 0'u64
  if op >= Equal:
    if not isKnown: dest = unset()
    elif op == Equal: dest = number(int(left.low == right.low and left.high == right.high))
    else: dest = number(int(isLess(left, right, isSigned)))
    return
  var low, high = unset()
  if isKnown:
    if op == 3 or op == 4:
      if (right.low or right.high) == 0'u64: return failure(DivByZero, "division by zero")
    elif (op == 5 or op == 6) and (right.high != 0'u64 or right.low > 127'u64):
      return failure(BadShift, "shift of a 128 bit value by " & $cast[int64](right.low))
    let x = compute(op, left, right, isSigned)
    low.bits = x.low
    high.bits = x.high
    low.init = true
    high.init = true
  result = storeScalar(m.mem, toPointer(a[6]), 8, 8, low)
  if not result.failed: result = storeScalar(m.mem, toPointer(a[7]), 8, 8, high)

proc randomFrom(m: Machine; state: Pointer; dest: var Scalar): Failure =
  ## `rand_r`, whose state belongs to the program.
  var s = unset()
  result = readPart(m, state, 4, s)
  if result.failed: return
  var now = uint32(s.bits and 0xffffffff'u64)
  dest = number(int(hostRandR(addr now)))
  result = storeScalar(m.mem, state, 4, 4, Scalar(bits: uint64(now), prov: NoAlloc, init: true))
  touch m, state, 4, true

proc entropy(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  let size = cast[int](a[1].bits)
  var s = buffer(max(0, min(size, 257)))      # more than 256 is an error of the system
  dest = number(int(hostGetentropy(data(s), size)))
  keepErrno m, h
  result = if dest.bits == 0'u64: put(m, toPointer(a[0]), s, size) else: ok()

proc allocatorStatistics(m: Machine; p: Pointer; size: int): Failure =
  ## `mi_stats_t`: a version, then counters of 24 bytes with the current value last. Number 2 is `committed`,
  ## number 8 `malloc_normal`.
  result = fillBytes(m.mem, p, size, 0'u8)
  for i in [2, 8]:
    let at = 8 + 24 * i + 16
    if not result.failed and at + 8 <= size:
      result = storeScalar(m.mem, p + at, 8, 8, number(heapInUse(m.mem)))

proc callExtern*(m: Machine; h: var Host; f: CFn; a: Regs; n: int; dest: var Scalar): Failure =
  ## The `case` has no `else`, so that the compiler finds a function that was forgotten here.
  result = ok()
  case f
  of FnMemcpy, FnMemmove:
    result = blockCall(m, f, a, dest)
    countCopy m.mem, h.site, toPointer(a[0]), cast[int](a[2].bits)
  of FnMemset, FnMemcmp, FnMemchr: result = blockCall(m, f, a, dest)
  of FnStrlen:
    var len = 0
    result = textLength(m, toPointer(a[0]), high(int), len)
    dest = number(len)
  of FnPrintf, FnDprintf, FnSprintf, FnSnprintf, FnPuts, FnFflush: result = printCall(m, h, f, a, n, dest)
  of FnPutchar: putByte m, h, a[0], dest
  of FnPopcount .. FnBswap64: result = bitCall(f, a[0].bits, dest)
  of FnAbs, FnLabs, FnLlabs: result = absCall(f, a[0], dest)
  of FnDiv, FnLdiv, FnLldiv: result = divCall(m, f, a)
  of FnClassify: dest = number(floatClass(a[0].bits, 11, 52))
  of FnClassifyf: dest = number(floatClass(a[0].bits and 0xffffffff'u64, 8, 23))
  of FnMalloc, FnCalloc, FnMemalign, FnAlignedAlloc, FnRealloc, FnFree, FnMiMalloc,
     FnMiCalloc, FnMiRealloc, FnMiFree, FnMiSize:
    if f in {FnFree, FnRealloc, FnMiFree, FnMiRealloc}: result = checkNoHandle(m, h, f, toPointer(a[0]))
    if not result.failed: result = heapCall(m, f, a, h.site, dest)
    let asked = if f in {FnMalloc, FnCalloc, FnAlignedAlloc}: 1'u64 elif f == FnRealloc: a[1].bits else: 0'u64
    if asked != 0'u64 and dest.bits == 0'u64 and not result.failed: setErrno m, h, ENOMEM
  of FnMmap: result = mapMemory(m, h, a, dest)
  of FnMunmap: result = unmapMemory(m, h, a, dest)
  of FnMsync: result = syncMemory(m, h, a, dest)
  of FnGetrandom: result = randomBytes(m, h, a, dest)
  of FnGetentropy: result = entropy(m, h, a, dest)
  of FnWide: result = wideCall(m, a, dest)
  of FnVaArg: result = checkNext(m.args, m.mem, toPointer(a[0]), ArgKind(int32Of(a[1])))
  of FnWrite, FnRead, FnClose, FnLseek, FnPread, FnPwrite, FnIsatty, FnFstat, FnFtruncate, FnFsync,
     FnGetdents, FnFallocate, FnDup, FnDup2, FnFileChmod, FnFlock, FnIoctl, FnReadv, FnWritev:
    result = fileCall(m, h, f, a, dest)
  of FnOpen, FnUnlink, FnStat, FnLstat, FnMkdir, FnRmdir, FnRename, FnAccess, FnChdir, FnReadlink, FnSetenv,
     FnUnsetenv, FnRemove, FnChmod, FnSymlink, FnLink, FnMkstemp, FnMkdtemp, FnTruncate:
    result = pathCall(m, h, f, a, n, dest)
  of FnGetcwd: result = currentFolder(m, h, a, dest)
  of FnRealpath: result = wholePath(m, h, a, dest)
  of FnGetenv: result = variable(m, toPointer(a[0]), dest)
  of FnGetpagesize: dest = number(PageSize)
  of FnRand: dest = number(int(hostRand()))
  of FnSrand: hostSrand uint32(a[0].bits and 0xffffffff'u64)
  of FnRandom: dest = number(hostRandom())
  of FnSrandom: hostSrandom uint32(a[0].bits and 0xffffffff'u64)
  of FnRandR: result = randomFrom(m, toPointer(a[0]), dest)
  of FnErrno: dest = toScalar(errnoPlace(m, h))
  of FnExitNow, FnExit:
    h.atOnce = f == FnExitNow
    exitWith h, a[0].bits
  of FnAtexit: h.atExit.add a[0]
  of FnAbort: hostAbort()
  of FnGetpid: dest = number(int(hostGetpid()))
  of FnGetuid: dest = number(int(hostGetuid()))
  of FnGeteuid: dest = number(int(hostGeteuid()))
  of FnGetgid: dest = number(int(hostGetgid()))
  of FnGetegid: dest = number(int(hostGetegid()))
  of FnGetppid: dest = number(int(hostGetppid()))
  of FnSysconf:
    let name = int32(a[0].bits and 0xffff'u64)
    dest = number(if name in ProcessorNames: Processors else: hostSysconf(name))
  of FnMiCollect, FnMiStatsMerge: discard
  of FnMiOption:
    # show_errors, show_stats and verbose are off in the release build of mimalloc
    if a[0].bits > 2'u64: result = failure(Unsupported, "the option " & $a[0].bits & " of mimalloc")
    else: dest = number(0)
  of FnMiStatsGet: result = allocatorStatistics(m, toPointer(a[1]), cast[int](a[0].bits))
  of FnAffinity:
    let size = cast[int](a[1].bits)
    if size < 8:
      setErrno m, h, EINVAL
      dest = number(-1)
    else:
      result = fillBytes(m.mem, toPointer(a[2]), size, 0'u8)
      if not result.failed: result = storeScalar(m.mem, toPointer(a[2]), 8, 8, number(cast[int](h.processors)))
      touch m, toPointer(a[2]), size, true
  of FnSin .. FnFmaf:
    dest = mathCall(f, a, n)
    keepErrno m, h
    when not defined(macosx):     # where functions of math.h leave errno alone
      # Nimony uses -fno-math-errno, which makes one instruction of `sqrt`.
      if f == FnSqrt and asF64(a[0]) < 0.0 or f == FnSqrtf and asF32(a[0]) < 0.0'f32: setErrno m, h, EDOM
  of FnSyscall:
    if a[0].bits notin 425'u64 .. 427'u64: return failure(Unsupported, "system call " & $a[0].bits)
    # io_uring: answer as a kernel without it, the library then uses epoll
    setErrno m, h, 38   # ENOSYS
    dest = number(-1)
  of FnVprintf .. FnVsnprintf, FnFopen, FnFdopen, FnFclose .. FnFileno,
     FnClockGettime .. FnAlarm:   # the other modules have them
    result = misplaced(f)
