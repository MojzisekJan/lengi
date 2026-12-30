## Other processes: fork, waitpid, exec, posix_spawn and kill. `fork` copies lengi itself, so the child goes on with a copy of the
## memory of the program and with the thread that called it. From then on a descriptor may be served by the other
## process and time passes for both, so waits take real time, see `forked` in `threads.nim`.
##
## An error in a child is printed by the child. It leaves the kind in memory that all these processes share, so
## that the first one does not end as if all was well. The memory is a file. A program that starts itself again gets a new
## lengi, which finds the name of the file in the environment, see `sharedEntry`.

import std / [os, strutils]
from std / posix / posix import CCharArray
import platform, messages, values, memory, code, cnames, transfer, externs, threads, signals, spawn

type
  Shell = object
    thread: int
    pid: int32

  Family* = object
    ## The processes that belong to this run.
    children: seq[int32]            ## of this process, that may still run
    shells: seq[Shell]              ## of `system`, one for each thread that waits
    childFinding: nil ptr int32     ## shared by all of them, nil before the first one is started
    sharedFile: string              ## with this memory, "" if another process removes it or there is none
    isChild*: bool
    parent: int32                   ## of a child
    spawns: Spawns

  Restart* = object
    ## How to start lengi with the same program once more, for a program that starts itself.
    options*: seq[string]
    dir*: string                    ## of the Leng files, as a whole path
    isAgain*: bool                  ## this lengi was started that way
    launcher*: string               ## the file that starts it, which the program knows as its own
    starter*: string                ## the file with the memory of the lengi that started this one, or ""

const
  PollTime = 1_000_000'i64          ## nanoseconds until a waiting parent looks again
  NoHang = 1'i32
  ESRCH = 3
  ReadWrite = 3'i32
  SharedFile = 1'i32
  OpenReadWrite = 2'i32

proc hostFork(): int32 {.importc: "fork", header: "<unistd.h>".}
proc hostWait(pid: int32; status: var int32; options: int32): int32 {.importc: "waitpid", header: "<sys/wait.h>".}
proc hostKill(pid, sig: int32): int32 {.importc: "kill", header: "<signal.h>".}
proc hostGetppid(): int32 {.importc: "getppid", header: "<unistd.h>".}
proc hostGetpgid(pid: int32): int32 {.importc: "getpgid", header: "<unistd.h>".}
proc hostSetpgid(pid, group: int32): int32 {.importc: "setpgid", header: "<unistd.h>".}
proc hostExecve(path: pointer; argv, env: CCharArray): int32 {.importc: "execve", header: "<unistd.h>".}
proc hostExecvp(file: pointer; argv: CCharArray): int32 {.importc: "execvp", header: "<unistd.h>".}
when defined(linux):
  proc hostExecvpe(file: pointer; argv, env: CCharArray): int32 {.importc: "execvpe", header: "<unistd.h>".}
else:
  proc hostExecvpe(file: pointer; argv, env: CCharArray): int32 = -1'i32   # macOS does not have it
proc hostMmap(address: nil pointer; size: uint; prot, flags, fd: int32; offset: int): nil pointer {.
  importc: "mmap", header: "<sys/mman.h>".}
proc hostExit(code: int32) {.importc: "exit", header: "<stdlib.h>".}
proc hostExitNow(code: int32) {.importc: "_exit", header: "<unistd.h>".}

proc hostMkstemp(path: pointer): int32 {.importc: "mkstemp", header: "<stdlib.h>".}
proc hostOpen(path: cstring; flags: int32): int32 {.importc: "open", header: "<fcntl.h>".}
proc hostClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}
proc hostUnlink(path: cstring): int32 {.importc: "unlink", header: "<unistd.h>".}
proc hostFtruncate(fd: int32; n: int): int32 {.importc: "ftruncate", header: "<unistd.h>".}
proc hostUnsetenv(name: cstring): int32 {.importc: "unsetenv", header: "<stdlib.h>".}
proc hostGetenv(name: cstring): unchecked cstring {.importc: "getenv", header: "<stdlib.h>".}

proc takeStarter*(): string =
  ## For `starter`, before the program runs. It and its children do not see the variable.
  var name = SharedName
  let value = hostGetenv(name.toCString)
  result = if value == nil: "" else: $cast[cstring](value)
  discard hostUnsetenv(name.toCString)

proc initFamily*(): Family =
  Family(children: @[], shells: @[], childFinding: nil, sharedFile: "", isChild: false, parent: 0'i32,
         spawns: initSpawns())

proc mapped(fd: int32): nil ptr int32 =
  let p = hostMmap(nil, 4096'u, ReadWrite, SharedFile, fd, 0)
  result = if cast[int](p) == -1: nil else: cast[nil ptr int32](p)

proc memoryOfStarter(again: Restart): nil ptr int32 =
  ## What the lengi that started this one shares.
  result = nil
  var path = again.starter
  if path.len == 0: return
  let fd = hostOpen(path.toCString, OpenReadWrite)
  if fd < 0'i32: return
  result = mapped(fd)
  discard hostClose(fd)

proc share(family: var Family; again: Restart): bool =
  ## Before another process is started.
  if family.childFinding == nil and again.isAgain: family.childFinding = memoryOfStarter(again)
  if family.childFinding == nil:
    var path = "/tmp/lengi-XXXXXX"
    let fd = hostMkstemp(cast[pointer](path.toCString))
    if fd >= 0'i32:
      if hostFtruncate(fd, 4096) == 0'i32: family.childFinding = mapped(fd)
      discard hostClose(fd)
      if family.childFinding == nil: discard hostUnlink(path.toCString)
      else: family.sharedFile = path
  if family.childFinding == nil: family.childFinding = cast[nil ptr int32](sharedMemory(4096))
  result = family.childFinding != nil

proc finish*(family: var Family) =
  ## In the first process.
  if family.sharedFile.len > 0: discard hostUnlink(family.sharedFile.toCString)
  family.sharedFile = ""

proc noteForStarter*(again: Restart; finding: int) =
  let shared = memoryOfStarter(again)
  if shared != nil: shared[] = int32(finding)

proc noteFinding*(family: Family; finding: int) =
  let shared = family.childFinding
  if shared != nil: shared[] = int32(finding)

proc findingOfChild*(family: Family): int =
  ## What lengi found in a child, 0 for nothing.
  let shared = family.childFinding
  if shared == nil: 0 else: int(shared[])

proc leave*(code: int; atOnce: bool) =
  ## The end of a child. It must not go back into the command line of lengi, which belongs to the first process.
  if atOnce: hostExitNow int32(code)
  hostExit int32(code)

proc fork(family: var Family; t: var Threads; h: Host; again: Restart; code: var int): Failure =
  if sharesMemory(h): return failure(Unsupported, "fork with memory that is mapped with MAP_SHARED")
  if hasTimers(t): return failure(Unsupported, "fork with a timerfd")
  if not share(family, again): return failure(Unsupported, "no memory for fork")
  let own = cGetpid()
  let pid = hostFork()
  code = int(pid)
  result = ok()
  if pid >= 0'i32: forked t, pid == 0'i32
  if pid > 0'i32: family.children.add pid
  elif pid == 0'i32:
    family.children = @[]
    family.shells = @[]
    family.isChild = true
    family.parent = own

proc wait(family: var Family; t: var Threads; m: Machine; which: int32; place: Scalar; options: int32; now: int64;
          code: var int; act: var Action): Failure =
  ## The host is asked again and again, so that the other threads go on.
  var status = 0'i32
  let pid = hostWait(which, status, options or NoHang)
  code = int(pid)
  result = ok()
  if pid == 0'i32 and (options and NoHang) == 0'i32:
    if interrupted(t):
      code = -EINTR
      return
    act = sleepUntil(t, now + PollTime)
    return
  if pid <= 0'i32: return
  if place.bits != 0'u64: result = storeScalar(m.mem, toPointer(place), 4, 4, number(int(status) and 0xffffffff))
  let stopped = (status and 0xff'i32) == 0x7f'i32 or status == 0xffff'i32
  let at = family.children.find(pid)
  if at >= 0 and not stopped: family.children.del at

proc kill(family: Family; s: Signals; pid, sig: int32; code: var int): Failure =
  ## Signal 0 only asks whether the process exists.
  if pid == cGetpid() and sendToSelf(s, sig): return ok()
  let isParent = family.isChild and pid == family.parent
  if sig != 0'i32 and pid != cGetpid() and family.children.find(pid) < 0 and not isParent:
    return failure(Unsupported, "kill of a process that this program has not started")
  result = ok()
  if isParent and hostGetppid() != pid: code = -ESRCH      # it has ended, its number may belong to another one
  else: code = int(hostKill(pid, sig))

proc fetchStrings(m: Machine; list: Pointer; dest: var seq[Buffer]): Failure =
  ## Of an array of C strings that ends with nil.
  var p = list
  result = ok()
  while true:
    var s = number(0)
    result = loadScalar(m.mem, p, 8, 8, s)
    if result.failed: return
    if not s.init: return failure(UninitUse, "a function of exec reads an uninitialised pointer", p.prov)
    if s.bits == 0'u64: return
    var text: Buffer = @[]
    result = fetchCString(m, toPointer(s), text)
    if result.failed: return
    dest.add text
    p.address += 8'u64

proc cString(s: string): Buffer =
  result = buffer(s.len)
  for i in 0 ..< s.len: result[i] = uint8(ord(s[i]))

proc isLengi(path: Buffer): bool =
  let own = cString(getAppFilename())
  var i = 0
  while path[i] == own[i] and own[i] != 0'u8: inc i
  result = path[i] == own[i]

proc text(b: Buffer): string =
  ## Up to the zero at its end.
  result = ""
  for c in b:
    if c != 0'u8: result.add char(c)

proc sharedEntry(family: Family; again: Restart; path: Buffer; given, env: seq[Buffer]; dest: var seq[Buffer]) =
  ## Adds the variable with the file of the shared memory if the new process may start the program again: it is lengi, or
  ## something names the file that starts the program. Any other child gets the environment of the program as it is.
  let file = if family.sharedFile.len > 0: family.sharedFile else: again.starter
  if file.len == 0 or again.launcher.len == 0: return
  let name = extractFilename(again.launcher)
  var isNamed = isLengi(path) or text(path).contains(name)
  for s in given: isNamed = isNamed or text(s).contains(name)
  for s in env: isNamed = isNamed or text(s).contains(again.launcher)     # a folder may have the short name
  if isNamed: dest.add cString(SharedName & "=" & file)

proc withLengi(args: seq[Buffer]; again: Restart): seq[Buffer] =
  ## For the program its own file is lengi. Its arguments come after those that start lengi.
  result = @[cString("lengi"), cString("--again")]
  for option in again.options: result.add cString(option)
  let lines = passLines()
  if lines >= 0'i32: result.add cString("--coverage-file:" & $lines)
  result.add cString(again.dir)
  for i in 1 ..< args.len: result.add args[i]

proc inherited(): seq[Buffer] =
  ## What a new process gets if the program names no other environment.
  result = @[]
  let list = hostEnvironment()
  var i = 0
  while list != nil and list[i] != nil:
    result.add cString($cast[cstring](list[i]))
    inc i

proc pointers(strings: var seq[Buffer]): seq[pointer] =
  result = @[]
  for i in 0 ..< strings.len: result.add data(strings[i])
  result.add cast[pointer](0)

proc fetchList(m: Machine; f: CFn; a: Regs; n: int; dest: var seq[Buffer]): Failure =
  ## The arguments from the second one up to nil, for `execl`.
  result = ok()
  for i in 1 ..< n:
    if a[i].bits == 0'u64: return
    var text: Buffer = @[]
    result = fetchCString(m, toPointer(a[i]), text)
    if result.failed: return
    dest.add text
  result = failure(BadCall, $f & " needs nil as its last argument")

proc exec(family: Family; m: Machine; h: Host; f: CFn; a: Regs; n: int; again: Restart; code: var int): Failure =
  ## Comes back only if it fails.
  if sharesMemory(h): return failure(Unsupported, $f & " with memory that is mapped with MAP_SHARED")
  var path: Buffer = @[]
  var args, env: seq[Buffer] = @[]
  result = fetchCString(m, toPointer(a[0]), path)
  if not result.failed:
    result = if f in {FnExecl, FnExeclp}: fetchList(m, f, a, n, args) else: fetchStrings(m, toPointer(a[1]), args)
  let hasEnv = f in {FnExecve, FnExecvpe}
  if not result.failed and hasEnv and a[2].bits != 0'u64: result = fetchStrings(m, toPointer(a[2]), env)
  if not result.failed: result = adoptEnvironment(m)
  if result.failed: return
  if not hasEnv: env = inherited()
  let own = env
  sharedEntry family, again, path, args, own, env
  if isLengi(path): args = withLengi(args, again)
  var argList = pointers(args)
  var envList = pointers(env)
  let argv = cast[CCharArray](addr argList[0])
  let envp = cast[CCharArray](addr envList[0])
  let old = hostEnvironment()
  if not hasEnv: setHostEnvironment cast[EnvironmentList](addr envList[0])
  code = int(case f
             of FnExecvp, FnExeclp: hostExecvp(data(path), argv)
             of FnExecvpe: hostExecvpe(data(path), argv, envp)
             else: hostExecve(data(path), argv, envp))
  setHostEnvironment old

proc spawnProgram(family: var Family; t: var Threads; m: Machine; h: Host; f: CFn; a: Regs; again: Restart;
                  code: var int): Failure =
  if sharesMemory(h): return failure(Unsupported, $f & " with memory that is mapped with MAP_SHARED")
  if hasTimers(t): return failure(Unsupported, $f & " with a timerfd")
  var path: Buffer = @[]
  var args, env: seq[Buffer] = @[]
  result = fetchCString(m, toPointer(a[1]), path)
  if not result.failed: result = fetchStrings(m, toPointer(a[4]), args)
  if not result.failed and a[5].bits != 0'u64: result = fetchStrings(m, toPointer(a[5]), env)
  if not result.failed: result = adoptEnvironment(m)
  if result.failed: return
  if not share(family, again): return failure(Unsupported, "no memory for " & $f)
  let own = env
  sharedEntry family, again, path, args, own, env
  if isLengi(path): args = withLengi(args, again)
  var argList = pointers(args)
  var envList = pointers(env)
  var pid = 0'i32
  result = spawn(family.spawns, m, f, toPointer(a[2]), toPointer(a[3]), path, cast[pointer](addr argList[0]),
                 cast[pointer](addr envList[0]), pid, code)
  if result.failed or code != 0: return
  forked t, false
  family.children.add pid
  if a[0].bits != 0'u64: result = storeScalar(m.mem, toPointer(a[0]), 4, 4, number(int(pid)))

proc startShell(family: Family; command: var Buffer; again: Restart): int32 =
  var path = cString("/bin/sh")
  var args = @[cString("sh"), cString("-c"), command]
  let own = inherited()
  var env = own
  sharedEntry family, again, path, args, own, env
  var argList = pointers(args)
  var envList = pointers(env)
  result = hostFork()
  if result == 0'i32:
    discard hostExecve(data(path), cast[CCharArray](addr argList[0]), cast[CCharArray](addr envList[0]))
    hostExitNow 127'i32

proc system(family: var Family; t: var Threads; m: Machine; h: Host; a: Regs; now: int64; code: var int;
            act: var Action; again: Restart): Failure =
  ## The first try starts the shell, the others ask whether it has ended. A signal does not end the wait.
  result = ok()
  code = 1
  if a[0].bits == 0'u64: return   # there is a shell
  var at = 0
  while at < family.shells.len and family.shells[at].thread != t.current: inc at
  if at == family.shells.len:
    if sharesMemory(h): return failure(Unsupported, "system with memory that is mapped with MAP_SHARED")
    if hasTimers(t): return failure(Unsupported, "system with a timerfd")
    var command: Buffer = @[]
    result = fetchCString(m, toPointer(a[0]), command)
    if not result.failed: result = adoptEnvironment(m)
    if result.failed: return
    discard share(family, again)
    let pid = startShell(family, command, again)
    code = int(pid)
    if pid < 0'i32: return
    forked t, false
    family.shells.add Shell(thread: t.current, pid: pid)
  var status = 0'i32
  let pid = hostWait(family.shells[at].pid, status, NoHang)
  if pid == 0'i32:
    act = sleepUntil(t, now + PollTime)
    return
  family.shells.del at
  code = if pid < 0'i32: -1 else: int(status)

proc processCall*(family: var Family; t: var Threads; s: Signals; m: Machine; h: var Host; f: CFn; a: Regs; n: int;
                  again: Restart; dest: var Scalar; act: var Action): Failure =
  result = checkArgs(f, a, n)
  if result.failed: return
  var code = 0
  case f
  of FnFork: result = fork(family, t, h, again, code)
  of FnWaitAny: result = wait(family, t, m, -1'i32, a[0], 0'i32, h.elapsed, code, act)
  of FnWaitpid: result = wait(family, t, m, int32Of(a[0]), a[1], int32Of(a[2]), h.elapsed, code, act)
  of FnWait4:
    if a[3].bits != 0'u64: return failure(Unsupported, "wait4 with a place for the used resources")
    result = wait(family, t, m, int32Of(a[0]), a[1], int32Of(a[2]), h.elapsed, code, act)
  of FnSystem: result = system(family, t, m, h, a, h.elapsed, code, act, again)
  of FnExecve, FnExecv, FnExecvp, FnExecvpe, FnExecl, FnExeclp: result = exec(family, m, h, f, a, n, again, code)
  of FnSpawnAttrInit .. FnSpawnFolderOf: result = spawnObjectCall(family.spawns, m, f, a, code)
  of FnSpawn, FnSpawnp: result = spawnProgram(family, t, m, h, f, a, again, code)
  of FnKill: result = kill(family, s, int32Of(a[0]), int32Of(a[1]), code)
  of FnRaise: result = kill(family, s, cGetpid(), int32Of(a[0]), code)
  of FnGetpgid: code = int(hostGetpgid(int32Of(a[0])))
  of FnSetpgid: code = int(hostSetpgid(int32Of(a[0]), int32Of(a[1])))
  else: result = misplaced(f)
  if act == Wait: return
  finished t
  if code == -EINTR or code == -ESRCH:
    setErrno m, h, -code
    code = -1
  elif code < 0: keepErrno m, h
  dest = number(code)
