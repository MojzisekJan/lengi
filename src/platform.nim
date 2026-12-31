## The differences between the systems that lengi runs on: Linux on x86-64 and macOS on ARM64. A program is compiled for
## the system of lengi, so the numbers here are those of the program as well. The errors, flags and sizes that are the
## same on both stay where they are used.

const FusesProducts* = defined(macosx)
  ## clang computes `a * b + c` with one rounding if the processor can. GCC does not for the plain x86-64.

const Inet4* = 2'i32                   ## `AF_INET`
const SharedName* = "LENGI_FOUND"
  ## The variable of the environment with the file in which a child leaves what lengi has found.

type
  ClockKind* = enum
    NoClock, RealClock, Monotonic, ProcessClock, ThreadClock

  EnvironmentList* = unchecked ptr UncheckedArray[unchecked cstring]   ## ends with nil

when defined(macosx):
  const
    Facts* = ["macosx", "macintosh", "osx", "posix", "unix", "arm64"]   ## what holds in `when defined`
    LongDoubleSize* = 8

    # <errno.h>
    EDEADLK* = 11
    EAGAIN* = 35
    ETIMEDOUT* = 60

    # files and memory
    PageSize* = 16384
    PathMax* = 1024
    MapAnonymous* = 0x1000
    SizeInStat* = 96                    ## the place of `st_size`
    ModeInStat* = 4
    LinksInStat* = 6
    FileSize* = 152                     ## of a `FILE`
    NonBlocking* = 4
    DontWait* = 0x80
    SendsWaitAnyway* = true             ## `send` does not look at MSG_DONTWAIT
    WaitAll* = 0x40
    NoSignal* = 0'i32                     ## for `send`: no SIGPIPE
    SocketLevel* = 0xffff'i32                  ## and the option `SO_TYPE`
    SocketKind* = 0x1008'i32
    PipePart* = 512                     ## a pipe that `poll` calls writable has room for this
    DupFdCloexec* = 67'i32
    Preallocate* = 42'i32               ## the command of `fcntl` that takes a `fstore_t`
    ReallocFrees* = false               ## `realloc` of a block to 0 bytes frees it and gives nil
    TerminalSettings* = 0x40487413'u64
    TerminalSize* = 72
    WindowSize* = 0x40087468'u64
    BytesToRead* = 0x4004667f'u64
    CloseOnExec* = [0x20006602'u64, 0x20006601'u64]   ## the requests `FIONCLEX` and `FIOCLEX`
    ProcessorNames* = [57'i32, 58'i32]  ## of `sysconf`
    PageCountName* = 200'i32            ## of `sysconf`: the pages of physical memory
    PageSizeName* = 29'i32

    MonotonicClock* = 6'i32

    # <math.h>, what `fpclassify` gives
    FpNan* = 1
    FpInfinite* = 2
    FpZero* = 3
    FpSubnormal* = 5
    FpNormal* = 4

    # <pthread.h>
    Recursive* = 2
    ErrorCheck* = 1
    MutexSize* = 64
    CondSize* = 48
    RwLockSize* = 200
    AttrSize* = 64
    CreateJoinable* = 1
    CreateDetached* = 2
    ThreadStack* = 512 shl 10          ## the default of `pthread_attr_getstacksize`
    # The first word of a lock: after the static initialiser, after `init` and by the first use. All others are no lock.
    MutexSigns* = [0x32AAABA7'u64, 0x4D55545A'u64, 0x32AAABA1'u64, 0x32AAABA2'u64, 0x32AAABA3'u64]
    CondSigns* = [0x3CB0B1BB'u64, 0x434F4E44'u64]
    RwLockSigns* = [0x2DA8B3B4'u64, 0x52574C4B'u64]
    OnceSigns* = [0x30B1BCBA'u64, 0'u64]
    KindPlace* = 0                      ## what the static initialisers of a mutex differ in
    MarkPlace* = 0                      ## what `pthread_mutex_destroy` changes, and to which value
    DestroyedMark* = 0
    OwnWriteLock* = EDEADLK             ## what `pthread_rwlock_tryrdlock` and `trywrlock` give then
    NoTime* = 22                        ## what `nanosleep` gives for nil

    # <signal.h>
    SignalInfo* = 0x40
    NoChildStop* = 8
    RestartFlag* = 2
    NoDefer* = 0x10
    ResetHandler* = 4
    Restorer* = 0
    ActionSize* = 16                    ## of `struct sigaction`
    MaskSize* = 4
    SignalSetSize* = 4                  ## of a `sigset_t`
    FlagsAt* = 12
    Inet6* = 30'i32                      ## `AF_INET6`
    NameInInfo* = 24                    ## the place of `ai_canonname` in `struct addrinfo`
    AddressInInfo* = 32
    FileLimit* = 8'i32                   ## `RLIMIT_NOFILE`
    FileSystemSize* = 64                ## of a `struct statvfs`

    MicrosecondSize* = 4                ## of `tv_usec`
    ErrorSignals* = [4, 5, 8, 10, 11]   ## of the running instruction

  proc staticKind*(word: uint64): int =
    if word == 0x32AAABA2'u64: Recursive elif word == 0x32AAABA1'u64: ErrorCheck else: 0

  proc clockKind*(id: int): ClockKind =
    case id
    of 0: RealClock
    of 4, 5, 6, 8, 9: Monotonic
    of 12: ProcessClock
    of 16: ThreadClock
    else: NoClock

  proc isPlainOption*(level, name: int): bool =
    ## The value of this option for `setsockopt` has no pointer in it.
    case level
    of 0xffff:               # SOL_SOCKET
      case name
      of 1, 4, 8, 0x10, 0x20, 0x80, 0x100, 0x200, 0x400, 0x1001 .. 0x1006, 0x1022, 0x1080: true
      else: false
    of 0:                    # IP
      case name
      of 2 .. 7, 9 .. 13, 19, 20, 24 .. 28, 66, 70 .. 73: true
      else: false
    of 41:                   # IPv6
      case name
      of 4, 9 .. 13, 27, 35 .. 37, 61, 62, 125: true
      else: false
    of 6:                    # TCP
      case name
      of 1, 2, 4, 8, 0x10, 0x20, 0x80, 0x101 .. 0x103, 0x105, 0x201: true
      else: false
    else: false

else:
  const
    Facts* = ["linux", "posix", "unix", "amd64", "x8664"]
    LongDoubleSize* = 16

    EDEADLK* = 35
    EAGAIN* = 11
    ETIMEDOUT* = 110

    PageSize* = 4096
    PathMax* = 4096
    MapAnonymous* = 0x20
    SizeInStat* = 48
    ModeInStat* = 24
    LinksInStat* = 16
    FileSize* = 216
    NonBlocking* = 0x800
    DontWait* = 0x40
    SendsWaitAnyway* = false
    WaitAll* = 0x100
    NoSignal* = 0x4000'i32                     ## for `send`: no SIGPIPE
    SocketLevel* = 1'i32                  ## and the option `SO_TYPE`
    SocketKind* = 3'i32
    PipePart* = 4096                     ## a pipe that `poll` calls writable has room for this
    DupFdCloexec* = 1030'i32
    Preallocate* = -1'i32
    ReallocFrees* = true
    TerminalSettings* = 0x5401'u64
    TerminalSize* = 36
    WindowSize* = 0x5413'u64
    BytesToRead* = 0x541B'u64
    CloseOnExec* = [0x5450'u64, 0x5451'u64]
    ProcessorNames* = [83'i32, 84'i32]
    PageCountName* = 85'i32
    PageSizeName* = 30'i32

    MonotonicClock* = 1'i32

    FpNan* = 0
    FpInfinite* = 1
    FpZero* = 2
    FpSubnormal* = 3
    FpNormal* = 4

    Recursive* = 1
    ErrorCheck* = 2
    MutexSize* = 40
    CondSize* = 48
    RwLockSize* = 56
    AttrSize* = 56
    CreateJoinable* = 0
    CreateDetached* = 1
    ThreadStack* = 8 shl 20
    MutexSigns* = [0'u64, 0'u64]
    CondSigns* = [0'u64, 0'u64]
    RwLockSigns* = [0'u64, 0'u64]
    OnceSigns* = [0'u64, 0'u64]
    KindPlace* = 16
    MarkPlace* = 16                     ## `__kind`
    DestroyedMark* = 0xffff_ffff
    OwnWriteLock* = 16
    NoTime* = 14

    SignalInfo* = 4
    NoChildStop* = 1
    RestartFlag* = 0x1000_0000
    NoDefer* = 0x4000_0000
    ResetHandler* = 0x8000_0000
    Restorer* = 0x0400_0000             ## glibc sets it for itself
    ActionSize* = 152
    MaskSize* = 8
    SignalSetSize* = 128
    FlagsAt* = 136
    Inet6* = 10'i32
    NameInInfo* = 32
    AddressInInfo* = 24
    FileLimit* = 7'i32
    FileSystemSize* = 112

    MicrosecondSize* = 8
    ErrorSignals* = [4, 5, 7, 8, 11]

  proc staticKind*(word: uint64): int =
    if word == 1'u64: Recursive elif word == 2'u64: ErrorCheck else: 0

  proc clockKind*(id: int): ClockKind =
    case id
    of 0, 5, 11: RealClock
    of 2: ProcessClock
    of 3: ThreadClock
    of 1, 4, 6, 7, 8, 9: Monotonic
    else: NoClock

  proc isPlainOption*(level, name: int): bool =
    ## The value of this option for `setsockopt` has no pointer in it. That of a filter or a table of the firewall has.
    case level
    of 1:                    # SOL_SOCKET
      case name
      of 1, 2, 5 .. 10, 12, 13, 15, 16, 18 .. 21, 25, 27, 29, 34 .. 37, 40, 42 .. 47, 49, 60 .. 67, 69, 70, 73, 74: true
      else: false
    of 0:                    # IP
      case name
      of 1 .. 15, 19 .. 22, 24, 32 .. 40, 49 .. 51: true
      else: false
    of 41:                   # IPv6
      case name
      of 1, 16 .. 29, 49, 51, 62, 66, 67, 70, 73 .. 76, 78: true
      else: false
    of 6:                    # TCP
      case name
      of 1 .. 13, 16 .. 18, 23 .. 25, 27, 30, 33, 34, 36, 37: true
      else: false
    of 17:                   # UDP
      case name
      of 1, 100 .. 104: true
      else: false
    else: false

proc hostFma*(a, b, c: float64): float64 {.importc: "fma", header: "<math.h>".}
proc hostFmaf*(a, b, c: float32): float32 {.importc: "fmaf", header: "<math.h>".}

# The functions of the host that only one of the systems has. Where one is missing, `cnames.nim` does not know its name,
# so no program gets to the empty ones here.

when defined(macosx):
  proc hostErrno*(): ptr int32 {.importc: "__error", header: "<errno.h>".}
  proc environPlace(): pointer {.importc: "_NSGetEnviron", header: "<crt_externs.h>".}
  proc makeFile(path: pointer): int32 {.importc: "mkstemp", header: "<stdlib.h>".}
  proc removeFile(path: pointer): int32 {.importc: "unlink", header: "<unistd.h>".}
  proc pipe(fds: pointer): int32 {.importc: "pipe", header: "<unistd.h>".}
  proc accept(fd: int32; address: nil pointer; size: nil ptr uint32): int32 {.
    importc: "accept", header: "<sys/socket.h>".}

  proc kevent(kq: int32; changes: pointer; n: int32; events: pointer; most: int32; timeout: pointer): int32 {.
    importc: "kevent", header: "<sys/event.h>".}
  proc hostKqueue*(): int32 {.importc: "kqueue", header: "<sys/event.h>".}

  proc hostKevent*(kq: int32; changes: pointer; n: int32; events: pointer; most: int32): int32 =
    ## Without waiting.
    var timeout: array[2, int64] = [0'i64, 0'i64]
    result = kevent(kq, changes, n, events, most, cast[pointer](addr timeout[0]))

  proc hostEnvironment*(): EnvironmentList = cast[ptr EnvironmentList](environPlace())[]
  proc setHostEnvironment*(list: EnvironmentList) = cast[ptr EnvironmentList](environPlace())[] = list

  proc hostMemoryFile*(): int32 =
    ## An open file without a name, -1 if there is none.
    var path = "/tmp/lengi-XXXXXX"
    result = makeFile(cast[pointer](path.toCString))
    if result >= 0'i32: discard removeFile(cast[pointer](path.toCString))

  proc hostMakeFolder*(path: pointer): nil pointer {.importc: "mkdtemp", header: "<unistd.h>".}
  proc hostPipe*(fds: pointer; flags: int32): int32 = pipe(fds)
  proc hostAccept*(fd: int32; address: nil pointer; size: nil ptr uint32; flags: int32): int32 =
    accept(fd, address, size)

  proc hostFallocate*(fd, mode: int32; off, n: int): int32 = -1'i32
  proc hostGetdents*(fd: int32; buf: pointer; n: int): int = -1
  proc hostGetrandom*(buf: pointer; n: int; flags: uint32): int = -1
  proc hostEpollCreate*(flags: int32): int32 = -1'i32
  proc hostEpollCtl*(ep, op, fd: int32; event: pointer): int32 = -1'i32
  proc hostEpollWait*(ep: int32; events: pointer; most, timeout: int32): int32 = -1'i32
  proc hostEventFd*(first: uint32; flags: int32): int32 = -1'i32

else:
  proc hostErrno*(): ptr int32 {.importc: "__errno_location", header: "<errno.h>".}
  proc memfdCreate(name: cstring; flags: uint32): int32 {.importc: "memfd_create", header: "<sys/mman.h>".}

  var environ {.importc: "environ", header: "<unistd.h>".}: pointer

  proc hostEnvironment*(): EnvironmentList =
    {.cast(assumeSync).}: result = cast[EnvironmentList](environ)

  proc setHostEnvironment*(list: EnvironmentList) =
    {.cast(assumeSync).}: environ = cast[pointer](list)

  proc hostMemoryFile*(): int32 =
    ## A file without a name that only lives in memory, -1 if there is none.
    var name = "lengi"
    result = memfdCreate(name.toCString, 0'u32)

  proc hostMakeFolder*(path: pointer): nil pointer {.importc: "mkdtemp", header: "<stdlib.h>".}
  proc hostPipe*(fds: pointer; flags: int32): int32 {.importc: "pipe2", header: "<unistd.h>".}
  proc hostAccept*(fd: int32; address: nil pointer; size: nil ptr uint32; flags: int32): int32 {.
    importc: "accept4", header: "<sys/socket.h>".}
  proc hostFallocate*(fd, mode: int32; off, n: int): int32 {.importc: "fallocate", header: "<fcntl.h>".}
  proc hostGetdents*(fd: int32; buf: pointer; n: int): int {.importc: "getdents64", header: "<dirent.h>".}
  proc hostGetrandom*(buf: pointer; n: int; flags: uint32): int {.importc: "getrandom", header: "<sys/random.h>".}
  proc hostEpollCreate*(flags: int32): int32 {.importc: "epoll_create1", header: "<sys/epoll.h>".}
  proc hostEpollCtl*(ep, op, fd: int32; event: pointer): int32 {.importc: "epoll_ctl", header: "<sys/epoll.h>".}
  proc hostEpollWait*(ep: int32; events: pointer; most, timeout: int32): int32 {.
    importc: "epoll_wait", header: "<sys/epoll.h>".}
  proc hostKqueue*(): int32 = -1'i32
  proc hostKevent*(kq: int32; changes: pointer; n: int32; events: pointer; most: int32): int32 = -1'i32
  proc hostEventFd*(first: uint32; flags: int32): int32 {.importc: "eventfd", header: "<sys/eventfd.h>".}

proc hostGetentropy*(buf: pointer; n: int): int32 {.importc: "getentropy", header: "<sys/random.h>".}

proc hostMmap(address: nil pointer; size: uint; prot, flags, fd: int32; offset: int): nil pointer {.
  importc: "mmap", header: "<sys/mman.h>".}

proc sharedMemory*(size: int): nil pointer =
  ## Zeros that the processes made later share, or nil.
  const
    ReadWrite = 3'i32
    SharedPages = int32(MapAnonymous or 1)
  result = hostMmap(nil, uint(size), ReadWrite, SharedPages, -1'i32, 0)
  if cast[int](result) == -1: result = nil
