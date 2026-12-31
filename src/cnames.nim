## The C functions that lengi knows, by name. The order matters: whole groups are recognised by their range.

import std / tables

type
  CFn* = enum
    FnMemcpy = "memcpy", FnMemmove = "memmove", FnMemset = "memset", FnMemcmp = "memcmp", FnMemchr = "memchr",
    FnStrlen = "strlen",
    FnPrintf = "printf", FnDprintf = "dprintf", FnSprintf = "sprintf", FnSnprintf = "snprintf", FnPuts = "puts",
    FnPutchar = "putchar",
    FnVprintf = "vprintf", FnVfprintf = "vfprintf", FnVsprintf = "vsprintf", FnVsnprintf = "vsnprintf",
    FnPopcount = "__builtin_popcount", FnPopcountll = "__builtin_popcountll",
    FnClz = "__builtin_clz", FnClzll = "__builtin_clzll", FnCtz = "__builtin_ctz", FnCtzll = "__builtin_ctzll",
    FnFfs = "__builtin_ffs", FnFfsll = "__builtin_ffsll",
    FnParity = "__builtin_parity", FnParityll = "__builtin_parityll",
    FnBswap16 = "__builtin_bswap16", FnBswap32 = "__builtin_bswap32", FnBswap64 = "__builtin_bswap64",
    FnAbs = "abs", FnLabs = "labs", FnLlabs = "llabs",
    FnDiv = "div", FnLdiv = "ldiv", FnLldiv = "lldiv",
    FnClassify = "__fpclassify", FnClassifyf = "__fpclassifyf",
    FnMalloc = "malloc", FnCalloc = "calloc", FnRealloc = "realloc", FnFree = "free",
    FnMiMalloc = "mi_malloc", FnMiCalloc = "mi_calloc", FnMiRealloc = "mi_realloc", FnMiFree = "mi_free",
    FnMiSize = "mi_usable_size",
    FnMmap = "mmap", FnMunmap = "munmap", FnMsync = "msync",
    FnWrite = "write", FnRead = "read", FnOpen = "open", FnClose = "close", FnLseek = "lseek",
    FnPread = "pread", FnPwrite = "pwrite", FnUnlink = "unlink", FnIsatty = "isatty",
    FnFstat = "fstat", FnStat = "stat", FnLstat = "lstat",
    FnDup = "dup", FnDup2 = "dup2", FnFileChmod = "fchmod", FnFlock = "flock", FnIoctl = "ioctl",
    FnChmod = "chmod", FnSymlink = "symlink", FnLink = "link", FnMkstemp = "mkstemp",
    FnMkdir = "mkdir", FnRmdir = "rmdir", FnRename = "rename", FnAccess = "access", FnGetcwd = "getcwd",
    FnFtruncate = "ftruncate", FnFsync = "fsync", FnChdir = "chdir", FnReadlink = "readlink", FnRemove = "remove",
    FnFallocate = "fallocate", FnGetdents = "getdents64", FnGetrandom = "getrandom", FnGetentropy = "getentropy",
    FnReadv = "readv", FnWritev = "writev", FnRealpath = "realpath", FnMkdtemp = "mkdtemp", FnTruncate = "truncate",
    FnSetenv = "setenv", FnUnsetenv = "unsetenv", FnGetenv = "getenv", FnGetpagesize = "getpagesize",
    FnRand = "rand", FnSrand = "srand", FnRandom = "random", FnSrandom = "srandom", FnRandR = "rand_r",
    FnMemalign = "posix_memalign", FnAlignedAlloc = "aligned_alloc",
    FnErrno = "__errno_location",
    FnExitNow = "_exit", FnExit = "exit", FnAtexit = "atexit", FnAbort = "abort",
    FnWide = "lengi_wide",      # see wide.nim
    FnVaArg = "lengi_va_arg",    # see `nextArgument` in ctoleng.nim
    FnGetuid = "getuid", FnGeteuid = "geteuid", FnGetgid = "getgid", FnGetegid = "getegid",
    FnGetpid = "getpid", FnGetppid = "getppid", FnSysconf = "sysconf", FnAffinity = "sched_getaffinity",
    FnSyscall = "syscall", FnMiCollect = "mi_collect",
    FnMiOption = "mi_option_is_enabled",
    # the calls of stdio.nim
    FnFopen = "fopen", FnFdopen = "fdopen", FnFflush = "fflush", FnFclose = "fclose", FnFprintf = "fprintf",
    FnFputs = "fputs", FnFputc = "fputc", FnFgets = "fgets", FnFgetc = "fgetc", FnFread = "fread", FnFwrite = "fwrite",
    FnFseek = "fseek", FnFtell = "ftell", FnRewind = "rewind", FnUngetc = "ungetc", FnFeof = "feof", FnFerror = "ferror",
    FnClearerr = "clearerr", FnSetvbuf = "setvbuf", FnFreopen = "freopen", FnFileno = "fileno",
    FnMiStatsMerge = "mi_stats_merge", FnMiStatsGet = "mi_stats_get",
    # the calls of times.nim
    FnClockGettime = "clock_gettime", FnClockGetres = "clock_getres", FnTimespecGet = "timespec_get",
    FnGettimeofday = "gettimeofday", FnTime = "time", FnClock = "clock", FnTzset = "tzset",
    FnLocaltimeR = "localtime_r", FnGmtimeR = "gmtime_r", FnLocaltime = "localtime", FnGmtime = "gmtime",
    FnMktime = "mktime", FnTimegm = "timegm", FnStrftime = "strftime",
    # the calls of folders.nim
    FnOpendir = "opendir", FnReaddir = "readdir", FnClosedir = "closedir",
    FnGlob = "glob", FnGlobfree = "globfree",
    # the calls of macos.nim
    FnMachTime = "mach_absolute_time", FnMachTimebase = "mach_timebase_info", FnSysctl = "sysctlbyname",
    FnEnviron = "_NSGetEnviron", FnProgramName = "getprogname",
    FnExecutablePath = "_NSGetExecutablePath",
    # the calls of cstrings.nim
    FnStrcmp = "strcmp", FnStrncmp = "strncmp", FnStrcasecmp = "strcasecmp", FnStrncasecmp = "strncasecmp",
    FnStrcpy = "strcpy", FnStrncpy = "strncpy", FnStrcat = "strcat", FnStrncat = "strncat",
    FnStrchr = "strchr", FnStrrchr = "strrchr",
    FnStrstr = "strstr", FnStrspn = "strspn", FnStrcspn = "strcspn", FnStrpbrk = "strpbrk", FnStrnlen = "strnlen",
    FnStrtok = "strtok", FnStrtokR = "strtok_r", FnStrdup = "strdup", FnStrndup = "strndup",
    FnStrerror = "strerror",
    FnAtoi = "atoi", FnAtol = "atol", FnAtoll = "atoll", FnAtof = "atof", FnStrtol = "strtol", FnStrtoll = "strtoll",
    FnStrtoul = "strtoul", FnStrtoull = "strtoull", FnStrtod = "strtod", FnStrtof = "strtof",
    FnStrtol23 = "__isoc23_strtol", FnStrtoll23 = "__isoc23_strtoll",       # they know the prefix `0b`
    FnStrtoul23 = "__isoc23_strtoul", FnStrtoull23 = "__isoc23_strtoull",
    FnIsalnum = "isalnum", FnIsalpha = "isalpha", FnIsblank = "isblank", FnIscntrl = "iscntrl", FnIsdigit = "isdigit",
    FnIsgraph = "isgraph", FnIslower = "islower", FnIsprint = "isprint", FnIspunct = "ispunct", FnIsspace = "isspace",
    FnIsupper = "isupper", FnIsxdigit = "isxdigit", FnTolower = "tolower", FnToupper = "toupper",
    # the calls of hostinfo.nim
    FnHtons = "htons", FnNtohs = "ntohs", FnHtonl = "htonl", FnNtohl = "ntohl",
    FnSigEmptySet = "sigemptyset", FnSigFillSet = "sigfillset", FnSigAddSet = "sigaddset", FnSigDelSet = "sigdelset",
    FnSigIsMember = "sigismember",
    FnInetNtop = "inet_ntop", FnInetPton = "inet_pton", FnInetAddr = "inet_addr",
    FnGetaddrinfo = "getaddrinfo", FnFreeaddrinfo = "freeaddrinfo", FnGaiStrerror = "gai_strerror",
    FnIfNametoindex = "if_nametoindex", FnIfIndextoname = "if_indextoname",
    FnGetrlimit = "getrlimit", FnSetrlimit = "setrlimit", FnGetrusage = "getrusage",
    FnStatvfs = "statvfs", FnFstatvfs = "fstatvfs", FnGethostname = "gethostname", FnUname = "uname",
    FnDlopen = "dlopen", FnDlsym = "dlsym", FnDlclose = "dlclose", FnDlerror = "dlerror",
    FnIconvOpen = "iconv_open", FnIconv = "iconv", FnIconvClose = "iconv_close",
    # the calls of threads.nim
    FnPthreadCreate = "pthread_create", FnPthreadExit = "pthread_exit", FnPthreadOnce = "pthread_once",
    FnStackWord = "lengi_stack_word", FnIsVariable = "lengi_is_variable",      # see `forCollector` in cfiles.nim
    FnSetjmp = "_setjmp", FnLongjmp = "longjmp",
    FnPthreadJoin = "pthread_join", FnPthreadDetach = "pthread_detach", FnPthreadSelf = "pthread_self",
    FnPthreadEqual = "pthread_equal", FnPthreadAffinity = "pthread_setaffinity_np",
    FnSchedAffinity = "sched_setaffinity", FnAttrInit = "pthread_attr_init", FnAttrDestroy = "pthread_attr_destroy",
    FnAttrStackSize = "pthread_attr_setstacksize", FnAttrStack = "pthread_attr_setstack",
    FnAttrDetached = "pthread_attr_setdetachstate",
    FnAttrGuard = "pthread_attr_setguardsize", FnAttrGetGuard = "pthread_attr_getguardsize",
    FnAttrGetStackSize = "pthread_attr_getstacksize", FnAttrGetStack = "pthread_attr_getstack",
    FnAttrGetDetached = "pthread_attr_getdetachstate",
    FnRwAttrInit = "pthread_rwlockattr_init", FnRwAttrDestroy = "pthread_rwlockattr_destroy",
    FnRwAttrKind = "pthread_rwlockattr_setkind_np",
    FnMutexAttrInit = "pthread_mutexattr_init", FnMutexAttrDestroy = "pthread_mutexattr_destroy",
    FnMutexAttrType = "pthread_mutexattr_settype", FnMutexInit = "pthread_mutex_init",
    FnMutexDestroy = "pthread_mutex_destroy", FnMutexLock = "pthread_mutex_lock",
    FnMutexTryLock = "pthread_mutex_trylock", FnMutexUnlock = "pthread_mutex_unlock",
    FnCondAttrInit = "pthread_condattr_init", FnCondAttrDestroy = "pthread_condattr_destroy",
    FnCondInit = "pthread_cond_init", FnCondDestroy = "pthread_cond_destroy", FnCondSignal = "pthread_cond_signal",
    FnCondBroadcast = "pthread_cond_broadcast", FnCondWait = "pthread_cond_wait",
    FnCondTimedWait = "pthread_cond_timedwait",
    FnRwLockInit = "pthread_rwlock_init", FnRwLockDestroy = "pthread_rwlock_destroy",
    FnRwLockRead = "pthread_rwlock_rdlock", FnRwLockTryRead = "pthread_rwlock_tryrdlock",
    FnRwLockWrite = "pthread_rwlock_wrlock", FnRwLockTryWrite = "pthread_rwlock_trywrlock",
    FnRwLockUnlock = "pthread_rwlock_unlock",
    FnUlockWait = "__ulock_wait", FnUlockWake = "__ulock_wake", FnThreadNumber = "pthread_threadid_np",
    FnFutex = "futex", FnGettid = "gettid", FnSchedYield = "sched_yield",
    FnUsleep = "usleep", FnSleep = "sleep", FnNanosleep = "nanosleep",
    # the calls of sockets.nim
    FnEpollCreate = "epoll_create", FnEpollCreate1 = "epoll_create1", FnEpollCtl = "epoll_ctl",
    FnEpollWait = "epoll_wait", FnPoll = "poll", FnFcntl = "fcntl", FnEventFd = "eventfd", FnSocket = "socket",
    FnSocketPair = "socketpair", FnBind = "bind", FnConnect = "connect", FnListen = "listen",
    FnShutdown = "shutdown", FnAccept = "accept", FnAccept4 = "accept4", FnSend = "send", FnSendTo = "sendto",
    FnSendMsg = "sendmsg",
    FnRecv = "recv", FnRecvFrom = "recvfrom", FnGetSockOpt = "getsockopt", FnSetSockOpt = "setsockopt",
    FnGetSockName = "getsockname", FnGetPeerName = "getpeername", FnPipe = "pipe", FnPipe2 = "pipe2",
    FnKqueue = "kqueue", FnKevent = "kevent",
    FnTimerCreate = "timerfd_create", FnTimerSet = "timerfd_settime", FnTimerGet = "timerfd_gettime",
    # the calls of processes.nim
    FnFork = "fork", FnWaitAny = "wait", FnWaitpid = "waitpid", FnWait4 = "wait4", FnExecve = "execve",
    FnExecv = "execv", FnExecvp = "execvp", FnExecvpe = "execvpe", FnExecl = "execl", FnExeclp = "execlp",
    # the ones of spawn.nim
    FnSpawnAttrInit = "posix_spawnattr_init", FnSpawnAttrDestroy = "posix_spawnattr_destroy",
    FnSpawnSetFlags = "posix_spawnattr_setflags", FnSpawnGetFlags = "posix_spawnattr_getflags",
    FnSpawnSetGroup = "posix_spawnattr_setpgroup", FnSpawnGetGroup = "posix_spawnattr_getpgroup",
    FnSpawnSetMask = "posix_spawnattr_setsigmask", FnSpawnGetMask = "posix_spawnattr_getsigmask",
    FnSpawnSetDefault = "posix_spawnattr_setsigdefault", FnSpawnGetDefault = "posix_spawnattr_getsigdefault",
    FnSpawnInit = "posix_spawn_file_actions_init", FnSpawnDestroy = "posix_spawn_file_actions_destroy",
    FnSpawnClose = "posix_spawn_file_actions_addclose", FnSpawnDup = "posix_spawn_file_actions_adddup2",
    FnSpawnOpen = "posix_spawn_file_actions_addopen", FnSpawnFolder = "posix_spawn_file_actions_addchdir_np",
    FnSpawnFolderOf = "posix_spawn_file_actions_addfchdir_np",
    FnSpawn = "posix_spawn", FnSpawnp = "posix_spawnp",
    FnKill = "kill",
    FnRaise = "raise", FnGetpgid = "getpgid", FnSetpgid = "setpgid", FnSystem = "system",
    # the calls of signals.nim
    FnSignal = "signal", FnSigaction = "sigaction", FnSetTimer = "setitimer", FnAlarm = "alarm",
    FnSin = "sin", FnCos = "cos", FnTan = "tan", FnAsin = "asin", FnAcos = "acos", FnAtan = "atan",
    FnSinh = "sinh", FnCosh = "cosh", FnTanh = "tanh", FnExp = "exp", FnExp2 = "exp2", FnExpm1 = "expm1",
    FnLog = "log", FnLog2 = "log2", FnLog10 = "log10", FnLog1p = "log1p", FnSqrt = "sqrt", FnCbrt = "cbrt",
    FnFloor = "floor", FnCeil = "ceil", FnTrunc = "trunc", FnRound = "round", FnFabs = "fabs",
    FnErf = "erf", FnErfc = "erfc", FnTgamma = "tgamma", FnLgamma = "lgamma",
    FnAsinh = "asinh", FnAcosh = "acosh", FnAtanh = "atanh",
    FnAtan2 = "atan2", FnPow = "pow", FnFmod = "fmod", FnHypot = "hypot", FnCopysign = "copysign",
    FnRint = "rint", FnNearbyint = "nearbyint", FnNextafter = "nextafter", FnRemainder = "remainder", FnFma = "fma",
    FnSinf = "sinf", FnCosf = "cosf", FnTanf = "tanf", FnExpf = "expf", FnLogf = "logf", FnSqrtf = "sqrtf",
    FnFloorf = "floorf", FnCeilf = "ceilf", FnTruncf = "truncf", FnRoundf = "roundf", FnFabsf = "fabsf",
    FnPowf = "powf", FnFmodf = "fmodf", FnAtan2f = "atan2f", FnLog2f = "log2f", FnLog10f = "log10f",
    FnAsinf = "asinf", FnAcosf = "acosf", FnAtanf = "atanf", FnSinhf = "sinhf", FnCoshf = "coshf",
    FnTanhf = "tanhf", FnExp2f = "exp2f", FnExpm1f = "expm1f", FnLog1pf = "log1pf", FnCbrtf = "cbrtf",
    FnAsinhf = "asinhf", FnAcoshf = "acoshf", FnAtanhf = "atanhf", FnErff = "erff", FnErfcf = "erfcf",
    FnTgammaf = "tgammaf", FnLgammaf = "lgammaf", FnRintf = "rintf", FnNearbyintf = "nearbyintf",
    FnHypotf = "hypotf", FnNextafterf = "nextafterf", FnRemainderf = "remainderf", FnFmaf = "fmaf"

proc within(id: int32; first, last: CFn): bool {.inline.} = id >= int32(ord(first)) and id <= int32(ord(last))

# the groups of the enum above, one for each module
proc isListCall*(id: int32): bool {.inline.} = within(id, FnVprintf, FnVsnprintf)
proc isStdioCall*(id: int32): bool {.inline.} = within(id, FnFopen, FnFileno)
proc isTimeCall*(id: int32): bool {.inline.} = within(id, FnClockGettime, FnStrftime)
proc isFolderCall*(id: int32): bool {.inline.} = within(id, FnOpendir, FnGlobfree)
proc isMacCall*(id: int32): bool {.inline.} = within(id, FnMachTime, FnExecutablePath)
proc isStringCall*(id: int32): bool {.inline.} = within(id, FnStrcmp, FnToupper)
proc isInfoCall*(id: int32): bool {.inline.} = within(id, FnHtons, FnIconvClose)
proc isIoCall*(id: int32): bool {.inline.} = within(id, FnEpollCreate, FnTimerGet)
proc isProcessCall*(id: int32): bool {.inline.} = within(id, FnFork, FnSystem)
proc isSignalCall*(id: int32): bool {.inline.} = within(id, FnSignal, FnAlarm)

proc returnsStruct*(id: int32): bool {.inline.} = within(id, FnDiv, FnLldiv)
  ## The address for the result is one more argument, behind the others.

proc mayWait*(id: int32): bool {.inline.} = within(id, FnPthreadCreate, FnAlarm)
  ## The calls of threads.nim, sockets.nim, processes.nim and signals.nim. `isFileCall` has some more.

proc isFileCall*(id: int32): bool {.inline.} =
  ## The ones of externs.nim that may wait or change what is known about descriptors.
  id == int32(ord(FnRead)) or id == int32(ord(FnWrite)) or id == int32(ord(FnClose)) or
    id == int32(ord(FnDup)) or id == int32(ord(FnDup2)) or id == int32(ord(FnReadv)) or id == int32(ord(FnWritev))

when defined(macosx):
  const Missing = [FnIconvOpen, FnIconv, FnIconvClose, FnFallocate, FnGetdents, FnGetrandom, FnErrno, FnAffinity, FnSyscall, FnPthreadAffinity,
                   FnSchedAffinity, FnFutex, FnGettid, FnEpollCreate, FnEpollCreate1, FnEpollCtl, FnEpollWait,
                   FnEventFd, FnAccept4, FnPipe2, FnTimerCreate, FnTimerSet, FnTimerGet, FnExecvpe]
else:
  const Missing = [FnMachTime, FnMachTimebase, FnSysctl,
                   FnEnviron, FnProgramName, FnExecutablePath, FnUlockWait, FnUlockWake, FnThreadNumber,
                   FnKqueue, FnKevent]

proc makeNames(): Table[string, int32] =
  result = initTable[string, int32]()
  for i in 0 .. ord(high(CFn)): result[$CFn(i)] = int32(i)   # a loop over the enum needs fewer than 128 values
  for f in Missing: result.del $f       # the system does not have it
  result["getc"] = int32(ord(FnFgetc))
  result["putc"] = int32(ord(FnFputc))
  result["getc_unlocked"] = int32(ord(FnFgetc))
  result["putc_unlocked"] = int32(ord(FnFputc))
  result["putchar_unlocked"] = int32(ord(FnPutchar))
  result["fseeko"] = int32(ord(FnFseek))     # `off_t` is a `long` on both systems
  result["ftello"] = int32(ord(FnFtell))
  result["_Exit"] = int32(ord(FnExitNow))
  result["ffs"] = int32(ord(FnFfs))
  result["ffsll"] = int32(ord(FnFfsll))
  result["__builtin_parityl"] = int32(ord(FnParityll))
  for name in ["ffsl", "__builtin_ffsl"]: result[name] = int32(ord(FnFfsll))
  for name in ["setjmp", "sigsetjmp", "__sigsetjmp"]: result[name] = int32(ord(FnSetjmp))
  for name in ["_longjmp", "siglongjmp"]: result[name] = int32(ord(FnLongjmp))
  when defined(macosx):
    result["__fpclassifyd"] = int32(ord(FnClassify))
    result["__error"] = int32(ord(FnErrno))
    result["__swbuf"] = int32(ord(FnFputc))      # `putc_unlocked` and `getc_unlocked` in the header
    result["__srget"] = int32(ord(FnFgetc))
    for prefix in ["_OSSwapInt", "__DARWIN_OSSwapInt"]:   # what `htons` and `htonl` stand for
      result[prefix & "16"] = int32(ord(FnHtons))
      result[prefix & "32"] = int32(ord(FnHtonl))

let fnNames = makeNames()

proc externId*(name: string): int32 = fnNames.getOrDefault(name, -1'i32)
