## One program, many inputs: `--inputs`. The program runs once up to its first call that the rest of the system could
## notice, see `isPrivate`. From there every input gets a process of its own, made with `fork`, so the start of the
## modules is not repeated. An input is stdin of the program, or a file whose name replaces the argument `@@`.
##
## The runs tell the first process through shared memory which error they found and for which procs they made code.
## The first process then makes this code itself, so that later runs start with it.

import std / [syncio, strutils, os, dirs, files, paths, algorithm, tables, monotimes]
import platform, values, modules, code, cnames, messages, trace, signals, report

const
  MaxLearned = 4096
  FilePlace* = "@@"        ## the argument that stands for the name of the input file

type
  Shared* = object
    found*: uint64                       ## `errorKey` of the report, or 0
    finding: Finding                     ## what the run ended with
    heapRefused: bool                    ## the program wanted more memory than the limit
    learnedCount: int32
    learned: array[MaxLearned, uint32]   ## the SymIds of the procs whose code was made

  Verdict* = enum
    Passed, Failing, Unknown             ## Unknown: something is not supported

  RunResult* = object
    heapRefused*: bool
    verdict*: Verdict
    key*: uint64                         ## equal for the same error at the same place
    finding*: Finding
    code*: int                           ## as a shell shows it
    stopped*: bool                       ## it took too long and was killed, the rest says nothing

  Batch* = ref object of RootObj
    ## What `eval.nim` asks for the next run. `runNext` belongs to the kind of the batch.
    shared*: unchecked ptr Shared
    input*, output*, err*: int32         ## files that all runs use in turn
    trace*: TracePtr                     ## nil unless inputs are made up
    asFile*: bool                        ## the input is a file and not stdin
    started: int32                       ## the running process, 0 if there is none
    startTime*: int64                    ## of that process
    until*: int64                        ## when that process is killed, 0: never
    isRun*: bool                         ## this process is one of the runs
    news: seq[SymId]                     ## procs whose code the ended runs had to make

  InputFiles* = ref object of Batch
    files: seq[string]
    next: int
    names: Table[uint64, string]         ## the first file with an error, by its key
    failed, unsupported, unread: int
    command: string                      ## to repeat a run, with `@@` or without a redirection

proc hostFork(): int32 {.importc: "fork", header: "<unistd.h>".}
proc hostWait(pid: int32; status: var int32; options: int32): int32 {.importc: "waitpid", header: "<sys/wait.h>".}
proc hostDup2(a, b: int32): int32 {.importc: "dup2", header: "<unistd.h>".}
proc hostSeek(fd: int32; offset: int; whence: int32): int {.importc: "lseek", header: "<unistd.h>".}
proc hostWrite(fd: int32; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc hostRead(fd: int32; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
proc hostTruncate(fd: int32; size: int): int32 {.importc: "ftruncate", header: "<unistd.h>".}
proc hostExitNow(code: int32) {.importc: "_exit", header: "<unistd.h>".}
proc hostMmap(address: nil pointer; size: uint; prot, flags, fd: int32; offset: int): nil pointer {.
  importc: "mmap", header: "<sys/mman.h>".}

proc hostKill(pid, signal: int32): int32 {.importc: "kill", header: "<signal.h>".}
proc hostClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}
proc hostSetTimer(which: int32; wanted, old: nil pointer): int32 {.importc: "setitimer", header: "<sys/time.h>".}

const
  Alarm = 14'i32       # SIGALRM
  Kill = 9'i32         # SIGKILL

proc wakeUp(signal: int32) {.cdecl.} =
  ## Has nothing to do, a signal with a handler ends `waitpid`.
  discard

proc setTimer(first, again: int64) =
  ## In microseconds, 0 switches it off.
  var times: array[4, int64] = [again div 1_000_000, again mod 1_000_000, first div 1_000_000, first mod 1_000_000]
  discard hostSetTimer(0'i32, addr times, nil)

proc waitUntil(pid: int32; status: var int32; until: int64): bool =
  ## False if the process still ran at that time. It is killed then.
  let left = (until - ticks(getMonoTime())) div 1000
  discard setHost(Alarm, cast[uint64](cast[pointer](wakeUp)))
  setTimer max(left, 1'i64), 100_000'i64      # again and again, the first signal may come before `waitpid`
  var ended = hostWait(pid, status, 0'i32)
  while ended < 0'i32 and ticks(getMonoTime()) < until: ended = hostWait(pid, status, 0'i32)
  setTimer 0, 0
  discard setHost(Alarm, 0'u64)
  result = ended == pid
  if not result:
    discard hostKill(pid, Kill)
    if hostWait(pid, status, 0'i32) < 0'i32: quit "lengi: lost the process of an input", 2

proc isPrivate*(id: int32): bool =
  ## The C function gives the same result in every run and nobody else notices the call, so it can come before the
  ## `fork`.
  let f = CFn(id)
  result = f in {FnMemcpy, FnMemmove, FnMemset, FnMemcmp, FnMemchr, FnStrlen, FnSprintf, FnSnprintf, FnErrno, FnSysconf,
                 FnAffinity, FnClockGettime, FnMiCollect, FnMiOption, FnMiStatsMerge, FnMiStatsGet, FnTime, FnClock,
                 FnAtexit} or
    isStringCall(id) or (f >= FnPopcount and f <= FnMiSize) or (f >= FnPthreadCreate and f <= FnNanosleep) or f >= FnSin

proc sharedMemory*(size: int): nil pointer =
  ## All zero. Nil if there is none.
  const
    ReadWrite = 3'i32
    SharedPages = int32(MapAnonymous or 1)
  result = hostMmap(nil, uint(size), ReadWrite, SharedPages, -1'i32, 0)
  if cast[int](result) == -1: result = nil

proc prepareBatch*(b: Batch; asFile, traced: bool): bool =
  ## Opens the files. False if the system refuses.
  b.shared = cast[unchecked ptr Shared](sharedMemory(sizeof(Shared)))
  if traced: b.trace = cast[TracePtr](sharedMemory(sizeof(Trace)))
  if b.shared == nil or (traced and b.trace == nil): return false
  b.input = hostMemoryFile()
  b.output = hostMemoryFile()
  b.err = hostMemoryFile()
  b.asFile = asFile
  result = b.input >= 0'i32 and b.output >= 0'i32 and b.err >= 0'i32
  if result and not asFile: result = hostDup2(b.input, 0'i32) == 0'i32

proc inputName*(b: Batch): string = "/dev/fd/" & $b.input
  ## The program opens the file again, so it gets a position of its own.

proc noteLearned*(b: Batch; s: SymId) =
  let n = b.shared.learnedCount
  if b.isRun and n < int32(MaxLearned):
    b.shared.learned[int(n)] = uint32(s)
    b.shared.learnedCount = n + 1'i32

proc noteFound*(b: Batch; key: uint64) =
  if b.isRun: b.shared.found = key

proc takeLearned*(b: Batch): seq[SymId] =
  ## What was learned since the last call. The next run has already started, so its list is not looked at.
  result = b.news
  b.news = @[]

proc addHash*(h: uint64; s: string): uint64 =
  result = h
  for c in items(s): result = (result xor uint64(ord(c))) * 0x100000001b3'u64

const HashStart* = 0xcbf29ce484222325'u64

proc errorKey*(kind: ErrorKind; places: openArray[SrcPos]): uint64 =
  ## Never 0. An endless loop is stopped anywhere, so its place says nothing.
  result = addHash(HashStart, $kind)
  if kind != StepLimit:
    for p in places: result = addHash(result, p.file & ":" & $p.line & ":" & $p.col)
  result = result or 1'u64

proc empty(fd: int32) =
  discard hostTruncate(fd, 0)
  discard hostSeek(fd, 0, 0'i32)

proc writeAll*(fd: int32; s: string): bool =
  var text = s
  var done = 0
  while done < s.len:
    let n = hostWrite(fd, cast[pointer](cast[uint](text.toCString) + uint(done)), s.len - done)
    if n <= 0: return false
    done += n
  result = true

proc replace*(fd: int32; s: string) =
  ## The contents of the file.
  empty fd
  if not writeAll(fd, s): quit "lengi: no room for an input or an output", 2
  discard hostSeek(fd, 0, 0'i32)

proc startRun*(b: Batch; input: string): bool =
  ## Makes the process for one input. True in the new process.
  empty b.input
  empty b.output
  empty b.err
  if not writeAll(b.input, input): quit "lengi: no room for the input", 2
  discard hostSeek(b.input, 0, 0'i32)
  b.shared.found = 0'u64
  b.shared.finding = NothingFound
  b.shared.heapRefused = false
  if b.trace != nil: reset b.trace
  b.shared.learnedCount = 0'i32
  flushFile stdout      # or the new process writes the rest once more
  flushFile stderr
  b.startTime = ticks(getMonoTime())
  let pid = hostFork()
  if pid < 0'i32: quit "lengi: cannot start a process for an input", 2
  result = pid == 0'i32
  if result:
    b.isRun = true
    discard hostDup2(b.output, 1'i32)
    discard hostDup2(b.err, 2'i32)
    renewStderr()
    for file in [b.output, b.err]:         # the program gets the numbers that it has in a plain run
      if file > 2'i32: discard hostClose(file)
    if not b.asFile and b.input > 2'i32: discard hostClose(b.input)
  else: b.started = pid

proc finishRun*(b: Batch; dest: var RunResult): bool =
  ## Waits for the last process. False if there was none.
  if b.started == 0'i32: return false
  var status = 0'i32
  var isStopped = false
  if b.until > 0'i64: isStopped = not waitUntil(b.started, status, b.until)
  elif hostWait(b.started, status, 0'i32) < 0'i32: quit "lengi: lost the process of an input", 2
  b.started = 0'i32
  result = true
  for i in 0 ..< int(b.shared.learnedCount): b.news.add SymId(b.shared.learned[i])
  let signal = int(status and 0x7f'i32)
  dest = RunResult(verdict: Passed, key: b.shared.found, finding: b.shared.finding,
                   heapRefused: b.shared.heapRefused, code: int((status shr 8'i32) and 0xff'i32),
                   stopped: isStopped)
  if isStopped: return
  if signal != 0:
    dest.code = 128 + signal
    if dest.key == 0'u64: dest.key = addHash(HashStart, "signal " & $signal) or 1'u64
  elif dest.finding != NothingFound and dest.key == 0'u64: dest.key = addHash(HashStart, "child")   # of the program
  if signal != 0 or dest.finding != NothingFound:
    dest.verdict = if signal == 0 and dest.finding == UnsupportedFound: Unknown else: Failing

proc endRun*(b: Batch; code: int; finding: Finding; heapRefused: bool) =
  ## At once, without the destructors of lengi.
  flushFile stdout
  flushFile stderr
  if b.isRun:
    b.shared.finding = finding
    b.shared.heapRefused = heapRefused
    hostExitNow int32(code)

proc contents*(fd: int32): string =
  result = ""
  discard hostSeek(fd, 0, 0'i32)
  var part = newString(65536)
  while true:
    let n = hostRead(fd, cast[pointer](part.toCString), part.len)
    if n <= 0: return
    result.add part.substr(0, n - 1)

proc showRun*(b: Batch) =
  ## What the last run has written.
  let text = contents(b.output)
  stdout.write text
  if text.len > 0 and text[text.len - 1] != '\n': stdout.write "\n"
  flushFile stdout
  stderr.write contents(b.err)
  flushFile stderr

proc commandFor*(command, file: string): string =
  ## Repeats the run with that file.
  let name = quoteShell(file)
  result = if command.contains(FilePlace): command.replace(FilePlace, name) else: command & " < " & name

method runNext*(b: Batch): bool {.base.} =
  ## Called in front of the first call that is not private and after each run. True in the process that has to go on
  ## with the program. The first process ends in here when there is nothing left to run.
  true

method learn*(b: Batch; p: Program; decl: Cursor) {.base.} =
  ## The first process has made the code of this proc, because a run needed it.
  discard

proc verdictText*(r: RunResult): string =
  if r.verdict == Unknown: "unsupported"
  elif r.code > 128: "signal " & $(r.code - 128)
  elif r.finding == LeaksFound: "leak"
  else: "error"

proc judge(b: InputFiles; r: RunResult) =
  let file = b.files[b.next - 1]
  if r.verdict == Passed: return
  if r.verdict == Unknown: inc b.unsupported else: inc b.failed
  if b.names.hasKey(r.key):
    stdout.write printable(file) & ": same as " & printable(b.names.getOrDefault(r.key)) & "\n"
  else:
    b.names[r.key] = file
    stdout.write printable(file) & ": " & verdictText(r) & "\n"
    showRun b
    stderr.write "lengi: repeat with: " & commandFor(b.command, file) & "\n"

proc finish(b: InputFiles) =
  let n = b.files.len
  stdout.write plural(n, "input") & ": " & $(n - b.failed - b.unsupported - b.unread) & " ok, " & $b.failed & " failed, " &
    $b.unsupported & " unsupported"
  if b.unread > 0: stdout.write ", " & $b.unread & " not read"
  if b.names.len > 0: stdout.write ", " & plural(b.names.len, "different report")
  stdout.write "\n"
  quit(if b.failed > 0: 101 elif b.unread > 0: 2 elif b.unsupported > 0: 103 else: 0)

method runNext*(b: InputFiles): bool =
  var r = default(RunResult)
  if finishRun(b, r): judge b, r
  result = false
  while b.next < b.files.len:
    let file = b.files[b.next]
    inc b.next
    try:
      let text = readFile(file)
      return startRun(b, text)
    except:
      inc b.unread
      flushFile stdout
      stderr.write "lengi: cannot read " & printable(file) & "\n"
  finish b

proc filesIn*(folder: string): seq[string] =
  ## In the order of their names. A file stands for itself.
  result = @[]
  if fileExists(folder): return @[folder]
  try:
    for kind, path in walkDir(paths.path(folder)):
      if kind in {pcFile, pcLinkToFile}: result.add $path
  except: discard
  sort result

proc newInputFiles*(files: seq[string]; command: string): InputFiles =
  InputFiles(shared: nil, trace: nil, asFile: false, isRun: false, news: @[], files: files, next: 0,
             names: initTable[uint64, string](), failed: 0, unsupported: 0, unread: 0, command: command)
