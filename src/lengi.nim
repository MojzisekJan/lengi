## lengi: runs a Nimony program from its Leng files and reports undefined behaviour. This is the command line.
##
## Leng is what the compiler makes of a program before it writes C: destructors, moves and generics are worked out.
## `nimony c -d:useMimalloc --nimcache:DIR prog.nim` writes a file `DIR/c/<main>/<module>.c.nif` for each module. The way
## through lengi:
##
## - `modules.nim` loads these files, `layout.nim` knows the types and their sizes. For structs and constants of C
##   headers it asks the C compiler once after loading, with `cheaders.nim`.
## - `lower.nim` turns a proc into the instructions of `code.nim` when it is called first. It has the statements,
##   `expressions.nim` the expressions, `symbols.nim` what the names stand for. `emitter.nim` writes the instructions,
##   `peephole.nim` shortens them.
## - `eval.nim` runs them on the memory of `memory.nim`. `arithmetic.nim`, `partial.nim` and `builtins.nim` compute.
## - `cnames.nim` knows the names of the C functions. `externs.nim` runs them, with `cmath.nim`, `printf.nim`,
##   `stdio.nim`, `cstrings.nim`, `times.nim`, `hostinfo.nim`, `folders.nim`, `sockets.nim`, `kqueue.nim`,
##   `macos.nim`, `processes.nim` and `signals.nim`. `platform.nim` has what differs between Linux and macOS.
## - `threads.nim` decides which thread runs, `races.nim` and `stores.nim` what the threads see of each other.
## - `leaks.nim` groups the blocks that are lost at the end. `report.nim` prints what was found, `costs.nim` the table
##   of `--costs`. `sandbox.nim` protects the files of the user.
##
## stdout and the exit code are those of the compiled program unless there is a report. What lengi cannot run has to
## end as `unsupported`. It must never be guessed or skipped.

import std / [syncio, algorithm, cmdline, strutils, os, osproc, dirs, paths, envvars]
import platform, values, modules, layout, symbols, eval, messages, report, processes, sandbox

const
  # the commits, set by build.sh
  lengiCommit {.strdefine.} = "unknown"
  nimonyCommit {.strdefine.} = "unknown"

  Usage = """lengi [options] prog.nim [args]
lengi [options] DIR [args]
lengi test [options] FOLDER
  Runs a Nimony program in an interpreter and stops at the first error: use after
  free, access out of bounds, uninitialised or invalid values, misaligned access,
  data races, deadlocks, locks taken in different orders, and others.
  Only code that runs is checked. A normal run without an error adds no output.
  DIR is a folder with *.c.nif files, made by `nimony c -d:useMimalloc -d:lengi`.
  test runs every program FOLDER/t*.nim and shows the output of those that fail.

  Usual steps: lengi prog.nim, correct the error, repeat until there is none. Then
  lengi --leaks prog.nim, and for threads lengi --leaks --many-seeds:100 prog.nim.

  -d:NAME, --define:NAME, --path:DIR
                 passed to the compiler
  --nimony:FILE  the compiler, default: the variable NIMONY, then `nimony` in PATH
  --leaks        report heap blocks that are not reachable at the end
  --track:N      show the history of heap block N. Reports name the number
  --track:N+OFFSET, --track:NAME, --track:NAME+OFFSET
                 show who wrote these bytes of block N or of a variable last
  --costs        print what the heap blocks of each source line cost: their number,
                 their bytes, the bytes copied, and the blocks that were never read
  --seed:N       another order of the threads and other addresses, default 0
  --many-seeds:N try the seeds 0 to N - 1, N is at least 1. Show only the first
                 run that fails, or the last one. --seed is ignored
  --max-steps:N  stop after N calls and jumps backwards, default 0: no limit
  --max-heap:N   malloc returns nil when the program needs more than N megabytes,
                 default 0: no limit. -d:nimMaxHeap=N does the same
  --sandbox[:FOLDER]
                 all files are read-only, except in FOLDER and in an empty /tmp.
                 No network and no other processes. Linux only, needs bwrap
  --format:text|json
                 json: every report is one JSON object on a line of stderr,
                 other messages of lengi begin with `lengi:`
  --color:auto|always|never
                 default: colours on a terminal, unless NO_COLOR is set
  -h, --help     this text
  --version      the commit of lengi and the one of the Nimony it was built with

Compiled files are kept in nimcache/lengi of the current folder.

Exit codes: 101 an error was found, 102 leaks were found, 103 the program needs something
lengi does not support, 2 wrong usage or a compile error, otherwise the code of the program.
With test: 101 a program failed, 103 lengi does not support one and the others passed."""

proc wholePath(path: string): string =
  result = path
  if not path.startsWith("/"):
    try: result = $dirs.getCurrentDir() & "/" & path
    except: discard

proc pathKey(source: string): string =
  ## Programs with the same file name in different folders need a cache each.
  var h = 0xcbf29ce484222325'u64
  for c in items(wholePath(source)): h = (h xor uint64(ord(c))) * 0x100000001b3'u64
  result = ""
  for i in 0 .. 7:
    result.add "0123456789abcdef"[int((h shr uint64(i * 4)) and 15'u64)]

proc compile(source, compiler, options: string; dir: var string): string =
  ## Compiles a program into a folder of its own and finds its Leng files there. Returns "" or the error message. The
  ## compiler prints only if it fails.
  const
    NotFound = 127   ## exit codes of the shell
    NotExecutable = 126
  let cache = "nimcache/lengi/" & splitFile(source).name & "-" & pathKey(source)
  try: createDir(paths.path(cache))
  except: return "cannot create the folder " & cache & " here, start lengi in a folder with write permission"
  let log = cache & "/compile.log"
  # The allocator of the default build is not known to lengi. This one calls plain C functions.
  let cmd = quoteShell(compiler) & " c -d:useMimalloc -d:lengi" & options & " --nimcache:" & quoteShell(cache) & " " &
            quoteShell(source) & " > " & quoteShell(log) & " 2>&1"
  let code = execShellCmd(cmd)
  if code == NotFound or code == NotExecutable:
    return "cannot run the compiler " & compiler & ", name it with --nimony:/path/to/nimony/bin/nimony"
  if code != 0:
    try: stderr.write readFile(log)
    except: discard
    result = "could not compile " & source
    if source.contains(' '): result.add ". The reason can be the space in this path, Nimony does not always accept one"
    return
  result = "the compiler " & compiler & " made no Leng files for " & source
  try:
    for kind, path in walkDir(paths.path(cache & "/c")):
      let folder = $path
      if kind == pcDir and fileExists(folder & "/" & splitFile(folder).name & ".c.nif"):
        dir = folder
        result = ""
  except: discard

proc complain(msg: string): int =
  writeMessage "lengi: " & msg & "\n"
  result = 2

proc refuse(msg: string): Ending = Ending(code: complain(msg), finding: NothingFound)

proc cChmod(path: cstring; mode: uint32): int32 {.importc: "chmod", header: "<sys/stat.h>".}
proc cFork(): int32 {.importc: "fork", header: "<unistd.h>".}
proc cWait(pid: int32; status: var int32; options: int32): int32 {.importc: "waitpid", header: "<sys/wait.h>".}
proc cOpen(path: cstring; flags: int32): int32 {.importc: "open", header: "<fcntl.h>".}
proc cDup2(a, b: int32): int32 {.importc: "dup2", header: "<unistd.h>".}
proc cClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}
proc cExit(code: int32) {.importc: "_exit", header: "<unistd.h>".}

proc cSeek(fd: int32; offset: int; whence: int32): int {.importc: "lseek", header: "<unistd.h>".}
proc cPread(fd: int32; p: pointer; n, offset: int): int {.importc: "pread", header: "<unistd.h>".}
proc cPwrite(fd: int32; p: pointer; n, offset: int): int {.importc: "pwrite", header: "<unistd.h>".}
proc cRead(fd: int32; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
proc cWrite(fd: int32; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc cIsatty(fd: int32): int32 {.importc: "isatty", header: "<unistd.h>".}
proc cPoll(files: pointer; n: uint; timeout: int32): int32 {.importc: "poll", header: "<poll.h>".}
proc cSockName(fd: int32; address, size: pointer): int32 {.importc: "getsockname", header: "<sys/socket.h>".}

proc openNull(fd, flags: int32) =
  var path = "/dev/null"
  discard cDup2(cOpen(path.toCString, flags), fd)

proc copyAll(source, dest: int32): bool =
  var part = newString(65536)
  while true:
    let n = cRead(source, cast[pointer](part.toCString), part.len)
    if n <= 0: return n == 0
    var done = 0
    while done < n:
      let written = cWrite(dest, cast[pointer](cast[int](part.toCString) + done), n - done)
      if written <= 0: return false
      done += written

proc inputArrives(): bool =
  ## Data or the end of the input on stdin within a second.
  var file: array[2, int32] = [0'i32, 1'i32]      # a `struct pollfd` for descriptor 0 and POLLIN
  result = cPoll(addr file, 1'u, 1000'i32) != 0'i32

proc isSocket(fd: int32): bool =
  var address: array[16, int64] = default(array[16, int64])
  var size = int32(sizeof(address))
  result = cSockName(fd, addr address, addr size) == 0'i32

proc keepInput(): bool =
  ## Makes stdin a file in memory with the whole input, so that every run can read it from the start. A terminal
  ## is replaced by an empty input, and so is a socket on which nothing arrives.
  if cIsatty(0'i32) != 0'i32:
    openNull 0'i32, 0'i32
    return true
  if not inputArrives():
    # Tools that start programs often leave a socket open there and never send anything.
    if isSocket(0'i32):
      openNull 0'i32, 0'i32
      return true
    stderr.write "lengi: waiting for the end of the input on stdin, use < /dev/null if there is none\n"
  let copy = hostMemoryFile()
  result = copy >= 0'i32 and copyAll(0'i32, copy) and cDup2(copy, 0'i32) == 0'i32

proc exitCode(status: int32): int =
  ## Of the result of `waitpid`, as a shell shows it.
  let signal = int(status and 0x7f'i32)
  if signal != 0: 128 + signal else: int((status shr 8'i32) and 0xff'i32)

type
  Capture = object
    ## A run in a process of its own. Its output and what lengi found are kept in files without a name.
    output, err, verdict: int32
    pid: int32             ## 0 in the new process

proc startCapture(c: var Capture): string =
  ## Comes back twice, as `fork` does. Returns "" or the error message.
  c = Capture(output: hostMemoryFile(), err: hostMemoryFile(), verdict: hostMemoryFile(), pid: -1'i32)
  if c.output < 0'i32 or c.err < 0'i32 or c.verdict < 0'i32: return "cannot keep the output of a run"
  c.pid = cFork()
  if c.pid < 0'i32: return "cannot start a process for a run"
  result = ""
  if c.pid == 0'i32:
    discard cDup2(c.output, 1'i32)
    discard cDup2(c.err, 2'i32)

proc writeVerdict(file: int32; ending: Ending) =
  ## Nothing is written if nothing was found. A program may have closed the file, that does no harm then.
  if ending.finding == NothingFound: return
  var finding = uint8(ord(ending.finding))
  if cPwrite(file, addr finding, 1, 0) != 1:
    discard complain("the kind of the error could not be kept, only the exit code " & $ending.code)

proc leaveCapture(c: Capture; ending: Ending) =
  ## The end of the new process.
  writeVerdict c.verdict, ending
  flushFile stdout
  cExit int32(ending.code)

proc endCapture(c: Capture; ending: var Ending): string =
  ## Waits for the process. It leaves no verdict if nothing was found, if it was killed or if it became another
  ## program. Then only the exit code counts. Returns "" or the error message.
  var status = 0'i32
  var finding = 0'u8     # stays if the file is empty
  if cWait(c.pid, status, 0'i32) < 0'i32: return "cannot wait for the process of a run"
  if cPread(c.verdict, addr finding, 1, 0) < 0 or int(finding) > ord(high(Finding)):
    return "cannot read the result of a run"
  ending = Ending(code: exitCode(status), finding: Finding(finding))
  result = ""

proc close(c: Capture) =
  for file in [c.output, c.err, c.verdict]:
    if file >= 0'i32: discard cClose(file)

proc show(c: Capture) =
  var complete = true
  for (saved, dest) in [(c.output, 1'i32), (c.err, 2'i32)]:
    if cSeek(saved, 0, 0'i32) != 0 or not copyAll(saved, dest): complete = false
  if not complete: discard complain("the output of the run could not be shown completely")

proc runSeeds(p: Program; args: seq[string]; opts: Options; seeds: int): Ending =
  ## Runs the seeds up to the first one with an error or with an exit code that is not 0. Shows only the output of the
  ## last run. It is kept and not made by another run, because a program can depend on more than the seed.
  if not keepInput(): return refuse("cannot keep the input for several runs")
  parseAll p
  var mine = opts
  if mine.style.color == AutoColor: mine.style.color = if useColor(AutoColor): AlwaysColor else: NoColor
  result = Ending(code: 0, finding: NothingFound)
  mine.seed = 0
  while true:
    discard cSeek(0'i32, 0, 0'i32)
    var c = default(Capture)
    var problem = startCapture(c)
    if problem.len == 0 and c.pid == 0'i32: leaveCapture c, run(p, args, mine)
    if problem.len == 0: problem = endCapture(c, result)
    if problem.len > 0:
      close c
      return refuse(problem)
    let isLast = result.code != 0 or mine.seed == seeds - 1
    if isLast:
      stderr.write "lengi: " &
        (if result.code == 0: plural(seeds, "seed") & " without an error"
         elif result.finding != NothingFound: "seed " & $mine.seed & " fails"
         else: "seed " & $mine.seed & " ends with exit code " & $result.code) & "\n"
      show c
    close c
    if isLast: return
    inc mine.seed

type
  Settings = object
    opts: Options
    verdict: int32          ## the file for `writeVerdict`, or -1
    seeds: int              ## 0: one run with `opts.seed`
    compiler: string
    compileOptions: string  ## quoted for the shell
    sandbox: bool
    writable: string        ## the folder that a sandboxed program may change, or ""
    name: string            ## `paramStr(0)` of the program if it is not the target
    passed: seq[string]     ## the options for lengi in the sandbox
    help, version: bool

proc parseNumber(option: string; lowest: int; dest: var int): bool =
  ## Of `--name:N`.
  try: dest = parseInt(option.substr(option.find(':') + 1))
  except: return false
  result = dest >= lowest

proc parseTrack(option: string; dest: var Track): bool =
  ## `--track:N`, `--track:N+OFFSET`, `--track:NAME` or `--track:NAME+OFFSET`.
  let place = option.substr("--track:".len)
  let plus = place.find('+')
  let what = if plus < 0: place else: place.substr(0, plus - 1)
  dest = Track(heapBlock: 0, name: "", offset: -1)
  if what.len == 0: return false
  if what[0] in {'0'..'9'}: result = parseNumber(":" & what, 1, dest.heapBlock)
  else:
    dest.name = what
    dest.offset = 0
    result = what[0] != '-'
  if plus >= 0 and result: result = parseNumber(":" & place.substr(plus + 1), 0, dest.offset)

proc parseOption(a: string; s: var Settings): bool =
  result = true
  if a == "--sandbox" or a.startsWith("--sandbox:"):
    s.sandbox = true
    s.writable = a.substr("--sandbox:".len)
    return a != "--sandbox:"
  s.passed.add a
  if a == "-h" or a == "--help": s.help = true
  elif a == "--version": s.version = true
  elif a == "--leaks": s.opts.leaks = true
  elif a.startsWith("--track:"): result = parseTrack(a, s.opts.track)
  elif a == "--costs": s.opts.costs = true
  elif a.startsWith("--seed:"): result = parseNumber(a, 0, s.opts.seed)
  elif a.startsWith("--many-seeds:"): result = parseNumber(a, 1, s.seeds)
  elif a.startsWith("--max-steps:"):
    var n = 0
    result = parseNumber(a, 0, n)
    s.opts.maxSteps = int64(n)
  elif a.startsWith("--max-heap:"): result = parseNumber(a, 0, s.opts.maxHeap)
  elif a == "--format:text": s.opts.style.json = false
  elif a == "--format:json": s.opts.style.json = true
  elif a == "--color:auto": s.opts.style.color = AutoColor
  elif a == "--color:always": s.opts.style.color = AlwaysColor
  elif a == "--color:never": s.opts.style.color = NoColor
  # these come only from `launcher` and `enterSandbox`
  elif a == "--again": s.opts.restart.isAgain = true
  elif a.startsWith("--program-name:"): s.name = a.substr("--program-name:".len)
  elif a.startsWith("--verdict:"):
    var file = 0
    result = parseNumber(a, 0, file)
    s.verdict = int32(file)
  elif a.startsWith("--nimony:"): s.compiler = a.substr("--nimony:".len)
  elif a.startsWith("-d:") or a.startsWith("--define:") or a.startsWith("--path:"):
    s.compileOptions.add " " & quoteShell(a)
    for name in ["-d:nimMaxHeap=", "--define:nimMaxHeap="]:
      if a.startsWith(name): result = parseNumber(":" & a.substr(name.len), 0, s.opts.maxHeap)
  else: result = false

proc launcher(target, dir: string; options: seq[string]): string =
  ## A file that runs the program in lengi, for a program that starts itself again. Returns "" if it cannot be written or
  ## if the folder is not one that the compiler has made.
  if not fileExists(wholePath(dir) & ".final.build.nif"): return ""
  result = dir & "/start"
  try:
    createDir(paths.path(result))
    result.add "/" & (if target.endsWith(".nim"): splitFile(target).name else: extractFilename(wholePath(dir)))
    var text = "#!/bin/sh\nexec " & quoteShell(getAppFilename()) & " --again"
    for option in options: text.add " " & quoteShell(option)
    text.add " " & quoteShell("--program-name:" & result) & " " & quoteShell(wholePath(dir)) & " \"$@\"\n"
    let known = try: readFile(result) except: ""
    if known != text: writeFile(result, text)
  except: return ""
  if cChmod(result.toCString, 0o755'u32) != 0'i32: result = ""

proc enterSandbox(target, dir: string; args: seq[string]; s: Settings): string =
  ## Comes back only if it fails. The compiler has finished, it needs to write.
  let whole = wholePath(dir)
  var command = s.passed
  if s.opts.style.color != AutoColor:
    command.add if s.opts.style.color == AlwaysColor: "--color:always" else: "--color:never"
  command.add "--program-name:" & args[0]
  if s.verdict >= 0'i32: command.add "--verdict:" & $s.verdict
  command.add whole
  for i in 1 ..< args.len: command.add args[i]
  let writable = if s.writable.len > 0: wholePath(s.writable) else: ""
  result = restartInSandbox(command, writable, @[whole, parentDir(wholePath(target))])

proc runTarget(target: string; args: seq[string]; s: Settings): Ending =
  var dir = target
  if target.endsWith(".nim"):
    if not fileExists(target): return refuse("no file " & target)
    let problem = compile(target, s.compiler, s.compileOptions, dir)
    if problem.len > 0: return refuse(problem)
  var named = args
  if s.name.len == 0:
    let start = launcher(target, dir, s.opts.restart.options)
    if start.len > 0: named[0] = start
  if s.sandbox: return refuse(enterSandbox(target, dir, named, s))
  let p = newProgram()
  let problem = loadProgram(p, dir)
  if problem.len > 0:
    if fileExists(target & ".nim"): return refuse("no folder " & target & ", for the program use " & target & ".nim")
    return refuse(problem)
  askHeaders p, dir, isKnownConstant
  var opts = s.opts
  opts.restart.dir = wholePath(dir)
  opts.restart.options.add "--program-name:" & named[0]
  if s.seeds > 0: result = runSeeds(p, named, opts, s.seeds)
  else: result = run(p, named, opts)

proc testFiles(folder: string; files: var seq[string]): string =
  ## In the order of their names. Returns "" or the error message.
  result = ""
  try:
    for kind, path in walkDir(paths.path(folder), checkDir = true):
      let name = extractFilename($path)
      if kind in {pcFile, pcLinkToFile} and name.startsWith("t") and name.endsWith(".nim"): files.add $path
  except: return "cannot read the folder " & folder
  if files.len == 0: result = "no programs t*.nim in " & folder
  sort files

proc runTests(folder: string; settings: Settings): int =
  var files: seq[string] = @[]
  let unreadable = testFiles(folder, files)
  if unreadable.len > 0: return complain(unreadable)
  var s = settings
  if s.opts.style.color == AutoColor: s.opts.style.color = if useColor(AutoColor): AlwaysColor else: NoColor
  openNull 0'i32, 0'i32
  var failed, unsupported = 0
  for file in files:
    stdout.write file & ": "
    flushFile stdout
    var c = default(Capture)
    var ending = default(Ending)
    var problem = startCapture(c)
    if problem.len == 0 and c.pid == 0'i32:
      s.verdict = c.verdict
      leaveCapture c, runTarget(file, @[file], s)
    if problem.len == 0: problem = endCapture(c, ending)
    if problem.len > 0:
      close c
      return complain(problem)
    stdout.write (case ending.finding
                  of ErrorFound: "error"
                  of LeaksFound: "leak"
                  of UnsupportedFound: "unsupported"
                  of NothingFound: (if ending.code == 0: "ok" else: "exit code " & $ending.code)) & "\n"
    flushFile stdout
    if ending.code != 0: show c
    if ending.finding == UnsupportedFound: inc unsupported
    elif ending.code != 0: inc failed
    close c
  stdout.write plural(files.len, "program") & ": " &
    $(files.len - failed - unsupported) & " ok, " & $failed & " failed, " & $unsupported & " unsupported\n"
  result = if failed > 0: 101 elif unsupported > 0: 103 else: 0

proc main(): int =
  var s = Settings(opts: Options(leaks: false, track: Track(heapBlock: 0, name: "", offset: -1), costs: false,
                                 maxSteps: 0'i64, seed: 0, maxHeap: 0,
                                 style: Style(json: false, color: AutoColor),
                                 restart: Restart(options: @[], dir: "", isAgain: false)),
                   verdict: -1'i32, seeds: 0, compiler: getEnv("NIMONY", "nimony"), compileOptions: "", sandbox: false,
                   writable: "", name: "", passed: @[], help: false, version: false)
  var targets: seq[string] = @[]
  var testing = false
  for i in 1 .. paramCount():
    let a = paramStr(i)
    if a.startsWith("-") and (testing or targets.len == 0):
      if not parseOption(a, s): return complain("cannot use the option " & a & ", see lengi --help")
      if not a.startsWith("--many-seeds:") and not a.startsWith("--sandbox") and not a.startsWith("--verdict:") and
          a != "--again" and not a.startsWith("--program-name:"):
        s.opts.restart.options.add a
    elif a == "test" and targets.len == 0 and not testing: testing = true
    else: targets.add a
  if s.help:
    stdout.write Usage & "\n"
    return 0
  if s.version:
    stdout.write "lengi " & lengiCommit & ", built with Nimony " & nimonyCommit & "\n"
    return 0
  if targets.len == 0 or (testing and targets.len > 1):
    stderr.write Usage & "\n"
    return 2
  if s.opts.costs and tracks(s.opts.track):
    return complain("--costs and --track cannot be used together")
  if s.sandbox:
    let problem = sandboxProblem(s.writable)
    if problem.len > 0: return complain(problem)
  let target = targets[0]
  if s.name.len > 0: targets[0] = s.name
  if testing: return runTests(target, s)
  let ending = runTarget(target, targets, s)
  if s.verdict >= 0'i32: writeVerdict s.verdict, ending
  result = ending.code

quit main()
