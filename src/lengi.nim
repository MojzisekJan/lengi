## lengi: runs a Nimony program from its Leng files and reports undefined behaviour. This is the command line.
## `cprogram.nim` prepares programs in C and in Nim 2, whose compiler writes C.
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
## - `cfiles.nim` finds the C files of the program. `ctokens.nim`, `cparse.nim`, `cinits.nim` and `cliterals.nim` read them,
##   `cunit.nim` has the types and the tree of a file, `cnodes.nim` and `cbuiltins.nim` the rules of C for expressions,
##   `crecords.nim` the layout of structs. `ctoleng.nim` writes the functions as Leng, which `lower.nim` takes.
##   `clibrary.nim` has some functions of the C library in C.
## - `threads.nim` decides which thread runs, `races.nim` and `stores.nim` what the threads see of each other.
##   `orders.nim` tries all orders, `points.nim` says which operations matter for that.
## - `leaks.nim` groups the blocks that are lost at the end. `report.nim` prints what was found, `costs.nim` the table
##   of `--costs`, with the changes of reference counts from `refcosts.nim`. `coverage.nim` lists the lines that did not
##   run. `sandbox.nim` protects the files of the
##   user.
## - `keephooks.nim`, `hookcheck.nim` and `hookruns.nim` are for `--hooks`: they keep the hooks of the program through the
##   compiler, decide what to test, and run the tests.
## - `keeplaws.nim`, `lawcheck.nim` and `lawruns.nim` are for `--laws`: they keep the procs that compare values through the
##   compiler, decide what to test, and run the tests with the values that `snapshots.nim` has copied.
## - `varparams.nim` and `exclusive.nim` are for `--exclusive`: which parameters are `var`, and what happened to the
##   location of each of them since the call.
## - `parts.nim` is for `--array-bounds`: the arrays in objects that pointers were made from.
## - `inputs.nim` runs a program once for each input, `fuzz.nim` makes up inputs with what `trace.nim` has noted.
## - `marks.nim` reads the comments for lengi in the source, `noalloc.nim` finds the procs with the pragma `noAlloc`.
##
## `capture.nim` runs a program in a process of its own, for `--many-seeds`, `--all-orders` and `lengi test`.
##
## stdout and the exit code are those of the compiled program unless there is a report. What lengi cannot run has to
## end as `unsupported`. It must never be guessed or skipped.

import std / [syncio, algorithm, cmdline, strutils, os, osproc, dirs, files, paths, envvars, monotimes]
import platform, values, modules, cfiles, layout, symbols, eval, messages, capture, orders, report, processes, sandbox
import signals, inputs, trace, fuzz, keephooks, varparams, keeplaws, faults, cprogram, sourcefiles, coverage

const
  # the commits, set by build.sh
  lengiCommit {.strdefine.} = "unknown"
  nimonyCommit {.strdefine.} = "unknown"

  Usage = """lengi [options] prog.nim [args]
lengi [options] prog.c [args]
lengi nim [options] prog.nim [args]
lengi [options] DIR [args]
lengi test [options] FOLDER
lengi fuzz [options] prog.nim [args]
  Runs a program in Nimony or C, or with nim one in Nim 2, in an interpreter and stops
  at the first error: use after
  free, access out of bounds, uninitialised or invalid values, misaligned access,
  data races, deadlocks, locks taken in different orders, and others.
  Only code that runs is checked. A normal run without an error adds no output.
  DIR is a folder with *.c.nif files, made by `nimony c -d:lengi`.
  test runs every program FOLDER/t*.nim and shows the output of those that fail.
  fuzz makes up inputs for the program, as stdin or as a file in place of the argument
  @@, until one leads to an error. It saves this input in the current folder. The program
  runs in the sandbox if there is one, see --sandbox. Linux only.

  Usual steps: lengi prog.nim, correct the error, repeat until there is none. Then
  lengi --leaks prog.nim, and for threads lengi --leaks --many-seeds:100 prog.nim.

  -d:NAME, --define:NAME, --path:DIR
                 passed to the compiler
  --nimony:FILE  the compiler, default: the variable NIMONY, then `nimony` in PATH
  --nim:FILE     the compiler for lengi nim, default: the variable NIM, then `nim` in PATH.
                 After the word nim, options that lengi does not know go to it
  --c-file:FILE  for prog.c: another C file of the program, for each file once
  --c-option:OPTION
                 for prog.c: an option for the C preprocessor, such as -DNAME or -IDIR
  --leaks        report heap blocks that are not reachable at the end. The comment
                 `# lengi: intended leak` where a block is allocated allows it
  --track:N      show the history of heap block N, and at the end what
                 still refers to it. Reports name the number
  --track:N+OFFSET, --track:NAME, --track:NAME+OFFSET
                 show who wrote these bytes of block N or of a variable last
  --costs        print what the heap blocks of each source line cost: their number,
                 their bytes, the bytes copied, the blocks that were never read, the
                 copies that were not needed, and the blocks that were not freed.
                 Then the changes of the reference counts of ref objects by line
  --coverage     print which lines of the program did not run. With --many-seeds and
                 test, the lines that did not run in any run
  --hooks        test the hooks =destroy, =wasMoved, =dup, =copy and =sink that the
                 program defines, with values that it destroys. Compiles it into a
                 folder of its own, where no hook is inlined or left out
  --laws         test `==`, `hash`, `<`, `<=` and the procs that compare for a sort with
                 values that the program compares: equal values need equal hashes,
                 and an order has no circles. Compiles it into a folder of its own,
                 where no such proc is inlined
  --exclusive    report a change of the location of a `var` parameter that is not made
                 through the parameter while the call runs. Compiles the program
                 into a folder of its own, where no such call is inlined
  --array-bounds report an access that goes beyond an array but stays in the same
                 object, when it is made with a pointer to the array or an element
  --seed:N       another order of the threads and other addresses, default 0
  --many-seeds:N try the seeds 0 to N - 1, N is at least 1. Show only the first
                 run that fails, or the last one. --seed is ignored
  --all-orders[:SECONDS]
                 try every order of the threads that can make a difference, for
                 60 seconds at most. 0: no limit. Exit code 104: not all were tried
  --max-switches:N
                 only orders with up to N switches away from a thread that could
                 go on, but every one of them
  --outcomes     do not stop at an error, show each different result
  --order:TEXT   repeat one order of --all-orders
  --inputs:PATH  run the program once for each file in the folder PATH, with the file
                 as stdin, or with its name in place of the argument @@. Show each
                 different error once. Linux only
                 With fuzz: the files are examples of good inputs to begin with
  --time:N       stop fuzz, --fail-allocs and --fail-calls after N seconds, default 60.
                 With fuzz and --runs there is no limit
  --runs:N       stop them after N runs
  --max-steps:N  stop after N calls and jumps backwards, default 0: no limit
  --max-heap:N   malloc returns nil when the program needs more than N megabytes,
                 default 0: no limit. -d:nimMaxHeap=N does the same
  --fail-allocs  run the program once for each place that allocates, and let the
                 allocation return nil in that run. Then once more for each place,
                 with all later allocations failing too. Show each different report
                 once, with the option that repeats its run. Limits: --runs:N,
                 default 1000, and --time:N, default 60 seconds
  --fail-calls   the same for the calls of open, read, write, connect, send, recv
                 and similar functions, which fail with a value in errno
  --fail-alloc:N, --fail-call:N
                 one run in which allocation N or call N fails
  --fail-allocs-from:N, --fail-calls-from:N
                 one run in which they all fail from number N on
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

Ctrl-C or SIGTERM: lengi shows where the program is, a second one ends it at once.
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

proc compiledFolder(cache: string): string =
  ## Where the compiler put the Leng files, or "".
  result = ""
  try:
    for kind, path in walkDir(paths.path(cache & "/c")):
      let folder = $path
      if kind == pcDir and fileExists(folder & "/" & splitFile(folder).name & ".c.nif"): result = folder
  except: discard

proc compile(source, compiler, options: string; hooks, laws, exclusive: bool; dir: var string): string =
  ## Compiles a program into a folder of its own and finds its Leng files there. Returns "" or the error message. The
  ## compiler prints only if it fails.
  const
    NotFound = 127   ## exit codes of the shell
    NotExecutable = 126
  let cache = "nimcache/lengi/" & splitFile(source).name & "-" & pathKey(source) &
              (if hooks: "-hooks" elif exclusive: "-exclusive" else: "") & (if laws: "-laws" else: "")
  try: createDir(paths.path(cache))
  except: return "cannot create the folder " & cache & " here, start lengi in a folder with write permission"
  let log = cache & "/compile.log"
  # lengi replaces the procs of either allocator. This one has fewer of them.
  let cmd = quoteShell(compiler) & " c -d:useMimalloc -d:lengi" & options & " --nimcache:" & quoteShell(cache) & " " &
            quoteShell(source) & " > " & quoteShell(log) & " 2>&1"
  forgetChanged cache
  var code = execShellCmd(cmd)
  noteSources cache
  if code == 0 and laws:
    var old: seq[OldFile] = @[]
    result = keepLaws(cache, old)
    if result.len > 0: return
    if old.len > 0: code = execShellCmd(cmd)
    if code != 0 and old.len > 0:     # it compiled before the change
      result = restore(old)
      if result.len > 0: return
      code = execShellCmd(cmd)
      if code == 0: writeMessage "lengi: note: calls that the compiler has inlined are not tested in this program\n"
  for step in 1 .. 2:
    if code != 0 or not hooks: break
    var changed = false
    result = if step == 1: keepHooks([cache], ".s.nif", changed)
             else: keepHooks([cache & "/c", compiledFolder(cache)], ".x.nif", changed)
    if result.len > 0: return
    if changed: code = execShellCmd(cmd)
  if code == 0 and exclusive:
    var old: seq[OldFile] = @[]
    result = keepCalls(cache, old)
    if result.len > 0: return
    if old.len > 0: code = execShellCmd(cmd)
    if code != 0 and old.len > 0:     # it compiled before the change
      result = restore(old)
      if result.len > 0: return
      code = execShellCmd(cmd)
      if code == 0: writeMessage "lengi: note: calls that the compiler has inlined are not checked in this program\n"
  if code == NotFound or code == NotExecutable:
    return "cannot run the compiler " & compiler & ", name it with --nimony:/path/to/nimony/bin/nimony"
  if code != 0:
    try: stderr.write readFile(log)
    except: discard
    result = "could not compile " & source
    if source.contains(' '): result.add ". The reason can be the space in this path, Nimony does not always accept one"
    return
  dir = compiledFolder(cache)
  result = if dir.len > 0: "" else: "the compiler " & compiler & " made no Leng files for " & source

proc complain(msg: string): int =
  writeMessage "lengi: " & msg & "\n"
  result = 2

proc refuse(msg: string): Ending = Ending(code: complain(msg), finding: NothingFound)

proc cChmod(path: cstring; mode: uint32): int32 {.importc: "chmod", header: "<sys/stat.h>".}
proc cOpen(path: cstring; flags: int32): int32 {.importc: "open", header: "<fcntl.h>".}
proc cCreate(path: cstring; flags: int32; mode: uint32): int32 {.importc: "open", header: "<fcntl.h>".}
proc cDup2(a, b: int32): int32 {.importc: "dup2", header: "<unistd.h>".}
proc cGetpid(): int32 {.importc: "getpid", header: "<unistd.h>".}
proc cClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}

proc cSeek(fd: int32; offset: int; whence: int32): int {.importc: "lseek", header: "<unistd.h>".}
proc cIsatty(fd: int32): int32 {.importc: "isatty", header: "<unistd.h>".}
proc cPoll(files: pointer; n: uint; timeout: int32): int32 {.importc: "poll", header: "<poll.h>".}
proc cSockName(fd: int32; address, size: pointer): int32 {.importc: "getsockname", header: "<sys/socket.h>".}

proc openNull(fd, flags: int32) =
  var path = "/dev/null"
  discard cDup2(cOpen(path.toCString, flags), fd)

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
  if copy > 2'i32: discard cClose(copy)

proc showAll(c: Capture) =
  if not show(c): discard complain("the output of the run could not be shown completely")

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
    if problem.len == 0 and c.pid == 0'i32: leaveCapture run(p, args, mine)
    if problem.len == 0: problem = endCapture(c, result)
    if problem.len > 0:
      close c
      return refuse(problem)
    let stop = passedStop()
    let isLast = result.code != 0 or stop != 0'i32 or mine.seed == seeds - 1
    if isLast:
      stderr.write "lengi: " &
        (if stop != 0'i32: "stopped during seed " & $mine.seed
         elif result.code == 0: plural(seeds, "seed") & " without an error"
         elif result.finding != NothingFound: "seed " & $mine.seed & " fails"
         else: "seed " & $mine.seed & " ends with exit code " & $result.code) & "\n"
      showAll c
    close c
    if stop != 0'i32: endBy stop
    if isLast: return
    inc mine.seed
    if mine.coverage == AllLines: mine.coverage = RanLines

type
  Settings = object
    opts: Options
    seeds: int              ## 0: one run with `opts.seed`
    compiler: string
    compileOptions: string  ## quoted for the shell
    cFiles, cOptions: seq[string]   ## for a program in C
    isNim: bool             ## the program is written in Nim 2
    nim: string             ## its compiler
    sandbox: bool
    writable: string        ## the folder that a sandboxed program may change, or ""
    name: string            ## `paramStr(0)` of the program if it is not the target
    linesElsewhere: bool    ## another process of lengi prints which lines ran
    passed: seq[string]     ## the options for lengi in the sandbox
    inputs: string          ## the folder with inputs, or ""
    limits: Limits          ## of fuzz, -1 seconds: not set
    fuzzing: bool
    failAllocs, failCalls: bool   ## every allocation, every call of a file or socket function fails in a run of its own
    answer: int32           ## the file for the input that `fuzz` finds, -1: this is the process that waits for it
    repeat: string          ## the command for a run like this one, but with one input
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
  elif a.startsWith("--nim:"):
    s.nim = a.substr("--nim:".len)
    result = s.nim.len > 0
  elif a.startsWith("--c-file:"): s.cFiles.add a.substr("--c-file:".len)
  elif a.startsWith("--c-option:"): s.cOptions.add a.substr("--c-option:".len)
  elif a == "--costs": s.opts.costs = true
  elif a == "--coverage": s.opts.coverage = AllLines
  elif a == "--hooks": s.opts.hooks = true
  elif a == "--laws": s.opts.laws = true
  elif a == "--exclusive": s.opts.exclusive = true
  elif a == "--array-bounds": s.opts.arrayBounds = true
  elif a.startsWith("--seed:"): result = parseNumber(a, 0, s.opts.seed)
  elif a.startsWith("--many-seeds:"): result = parseNumber(a, 1, s.seeds)
  elif a == "--all-orders" or a.startsWith("--all-orders:"):
    s.opts.orders.mode = Explore
    if a != "--all-orders": result = parseNumber(a, 0, s.opts.orders.seconds)
  elif a.startsWith("--max-switches:"): result = parseNumber(a, 0, s.opts.orders.bound)
  elif a == "--outcomes": s.opts.orders.outcomes = true
  elif a.startsWith("--order:"):
    s.opts.orders.mode = Replay
    s.opts.orders.plan = a.substr("--order:".len)
    result = isOrder(s.opts.orders.plan)
  elif a.startsWith("--inputs:"):
    s.inputs = a.substr("--inputs:".len)
    result = s.inputs.len > 0
  elif a.startsWith("--time:"): result = parseNumber(a, 1, s.limits.seconds)
  elif a.startsWith("--runs:"): result = parseNumber(a, 1, s.limits.runs)
  elif a.startsWith("--max-steps:"):
    var n = 0
    result = parseNumber(a, 0, n)
    s.opts.maxSteps = int64(n)
  elif a.startsWith("--max-heap:"): result = parseNumber(a, 0, s.opts.maxHeap)
  elif a == "--fail-allocs": s.failAllocs = true
  elif a == "--fail-calls": s.failCalls = true
  elif a.startsWith("--fail-call:") or a.startsWith("--fail-calls-from:"):
    s.opts.faults.on = true
    s.opts.faults.calls.andLater = a.startsWith("--fail-calls-from:")
    result = parseNumber(a, 1, s.opts.faults.calls.failAt)
  elif a.startsWith("--fail-alloc:") or a.startsWith("--fail-allocs-from:"):
    s.opts.faults.on = true
    s.opts.faults.allocs.andLater = a.startsWith("--fail-allocs-from:")
    result = parseNumber(a, 1, s.opts.faults.allocs.failAt)
  elif a == "--format:text": s.opts.style.json = false
  elif a == "--format:json": s.opts.style.json = true
  elif a == "--color:auto": s.opts.style.color = AutoColor
  elif a == "--color:always": s.opts.style.color = AlwaysColor
  elif a == "--color:never": s.opts.style.color = NoColor
  # these come only from `launcher` and `enterSandbox`
  elif a == "--again": s.opts.restart.isAgain = true
  elif a.startsWith("--program-name:"): s.name = a.substr("--program-name:".len)
  elif a.startsWith("--repeat:"): s.repeat = a.substr("--repeat:".len)
  elif a.startsWith("--answer:"):
    var file = 0
    result = parseNumber(a, 0, file)
    s.answer = int32(file)
  elif a.startsWith("--coverage-file:"):
    var file = 0
    result = parseNumber(a, 3, file)
    s.linesElsewhere = result
    if result: keepLines int32(file)
    if s.opts.coverage == NoLines: s.opts.coverage = RanLines
  elif a.startsWith("--verdict:"):
    var file = 0
    result = parseNumber(a, 3, file)
    if result: keepResult int32(file)
  elif a.startsWith("--nimony:"): s.compiler = a.substr("--nimony:".len)
  elif a.startsWith("-d:") or a.startsWith("--define:") or a.startsWith("--path:"):
    s.compileOptions.add " " & quoteShell(a)
    for name in ["-d:nimMaxHeap=", "--define:nimMaxHeap="]:
      if a.startsWith(name): result = parseNumber(":" & a.substr(name.len), 0, s.opts.maxHeap)
  elif s.isNim and a.len > 2: s.compileOptions.add " " & quoteShell(a)      # the compiler refuses what it does not know
  else: result = false

proc launcher(target, dir: string; options: seq[string]): string =
  ## A file that runs the program in lengi, for a program that starts itself again. Returns "" if it cannot be written or
  ## if the folder is not one that the compiler has made.
  if not fileExists(wholePath(dir) & ".final.build.nif"): return ""
  result = dir & "/start"
  try:
    createDir(paths.path(result))
    result.add "/" & (if target.endsWith(".nim") or target.endsWith(".c"): splitFile(target).name else: extractFilename(wholePath(dir)))
    var text = "#!/bin/sh\nexec " & quoteShell(getAppFilename()) & " --again"
    for option in options: text.add " " & quoteShell(option)
    text.add " " & quoteShell("--program-name:" & result) & " " & quoteShell(wholePath(dir)) & " \"$@\"\n"
    let known = try: readFile(result) except: ""
    if known == text: return
    var made = result & "-" & $cGetpid()     # another run of the program may read the file right now
    writeFile made, text
    if cChmod(made.toCString, 0o755'u32) != 0'i32: return ""
    moveFile path(made), path(result)
  except: result = ""

proc enterSandbox(target, dir: string; args: seq[string]; s: Settings): string =
  ## Comes back only if it fails. The compiler has finished, it needs to write.
  let whole = wholePath(dir)
  var command = if s.fuzzing: @["fuzz"] else: @[]
  for a in s.passed: command.add a
  if s.opts.style.color != AutoColor:
    command.add if s.opts.style.color == AlwaysColor: "--color:always" else: "--color:never"
  command.add "--program-name:" & args[0]
  let file = passResult()
  if file >= 0'i32: command.add "--verdict:" & $file
  if s.linesElsewhere: command.add "--coverage-file:" & $passLines()
  if s.answer >= 0'i32: command.add "--answer:" & $s.answer
  if s.repeat.len > 0: command.add "--repeat:" & s.repeat
  command.add whole
  for i in 1 ..< args.len: command.add args[i]
  let writable = if s.writable.len > 0: wholePath(s.writable) else: ""
  var needed = @[whole, parentDir(wholePath(target))]
  if s.inputs.len > 0: needed.add wholePath(s.inputs)
  if s.opts.exclusive: needed.add parentDir(parentDir(whole))
  result = restartInSandbox(command, writable, needed)

proc startBatch(p: Program; args: seq[string]; opts: Options; b: Batch; traced = false): Ending =
  ## Comes back only if the program ends before it reads an input.
  var own = args
  let at = own.find(FilePlace)
  if not prepareBatch(b, at >= 0, traced): return refuse("cannot keep the output of a run")
  if at >= 0:
    openNull 0'i32, 0'i32
    own[at] = inputName(b)
  parseAll p
  var mine = opts
  mine.batch = b
  if mine.style.color == AutoColor: mine.style.color = if useColor(AutoColor): AlwaysColor else: NoColor
  result = run(p, own, mine)
  if result.finding == NothingFound: result = refuse("the program ends before it reads an input")

proc commandLine(s: Settings; args: seq[string]): string =
  ## To run the program once as in a batch.
  result = "lengi"
  if s.sandbox: result.add " " & quoteShell("--sandbox" & (if s.writable.len > 0: ":" & s.writable else: ""))
  for a in s.passed:
    if not (a.startsWith("--inputs:") or a.startsWith("--time:") or a.startsWith("--runs:") or a.startsWith("--fail-")):
      result.add " " & quoteShell(a)
  for a in args: result.add " " & (if a == FilePlace: FilePlace else: quoteShell(a))

proc runInputs(p: Program; args: seq[string]; opts: Options; s: Settings): Ending =
  let files = filesIn(s.inputs)
  if files.len == 0: return refuse("no files in " & s.inputs)
  result = startBatch(p, args, opts, newInputFiles(files, s.repeat))

proc limitRuns(opts: var Options): Repeat =
  ## The limits of `fuzz` for one run.
  const
    StepLimit = 5_000_000'i64
    HeapLimit = 1024      # megabytes
  result = Repeat(steps: "", heap: "")
  if opts.maxSteps == 0'i64:
    opts.maxSteps = StepLimit
    result.steps = "--max-steps:" & $StepLimit
  if opts.maxHeap == 0:
    opts.maxHeap = HeapLimit
    result.heap = "--max-heap:" & $HeapLimit

proc runFuzzer(p: Program; args: seq[string]; opts: Options; s: Settings): Ending =
  var mine = opts
  var limits = s.limits
  let repeat = limitRuns(mine)
  if limits.seconds < 0: limits.seconds = if limits.runs > 0: 0 else: 60
  var seeds: seq[string] = @[]
  if s.inputs.len > 0:
    seeds = filesIn(s.inputs)
    if seeds.len == 0: return refuse("no files in " & s.inputs)
  let f = newFuzzer(seeds, opts.seed, limits, s.answer, repeat)
  result = startBatch(p, args, mine, f, traced = true)

proc saveNew(file, text: string): bool =
  ## Replaces a file of that name. If it is a link, the link is replaced and not the file that it leads to.
  const
    WriteOnly = 1'i32
    CreateNew = when defined(linux): 0o300'i32 else: 0xa00'i32     # O_CREAT and O_EXCL
  try: removeFile path(file)
  except: discard
  var name = file
  let fd = cCreate(name.toCString, WriteOnly or CreateNew, 0o644'u32)
  result = fd >= 0'i32 and writeAll(fd, text)
  if fd >= 0'i32: discard cClose(fd)

proc endSearch(pid: int32; name: string; s: Settings): Ending =
  ## Waits for the search and saves the input that it has found. The search itself may be in the sandbox.
  var status = 0'i32
  if cWait(pid, status, 0'i32) < 0'i32: return refuse("cannot wait for the process of the search")
  let code = exitCode(status)
  result = Ending(code: code, finding: if code in 101 .. 103: Finding(code - 100) else: NothingFound)
  var options, key, input = ""
  if result.finding != ErrorFound: return
  var opts = s.opts
  if not readAnswer(s.answer, limitRuns(opts), options, key, input):
    return refuse("the failing input is lost, the program has changed the file for it")
  let file = splitFile(name.strip(leading = false, chars = {'/'})).name & "-" & key & ".input"
  if not saveNew(file, input): return refuse("cannot save the input " & shown(input) & " as " & file)
  var command = s.repeat
  if options.len > 0: command = "lengi " & options & command.substr("lengi".len)
  stderr.write "lengi: input: " & shown(input) & ", saved as " & file & "\n"
  stderr.write "lengi: repeat with: " & commandFor(command, file) & "\n"

proc trialRun(p: Program; args: seq[string]; opts: Options; c: var Capture; ending: var Ending; patience: int64;
              late: var bool): string =
  ## One run in a process of its own, stopped after `patience` nanoseconds if that is not 0. Returns "" or the error
  ## message.
  discard cSeek(0'i32, 0, 0'i32)
  c = default(Capture)
  result = startCapture(c)
  if result.len == 0 and c.pid == 0'i32: leaveCapture run(p, args, opts)
  late = false
  if result.len == 0:
    result = if patience > 0'i64: endCaptureWithin(c, ending, patience, late) else: endCapture(c, ending)

proc reportKey(errors: string): string =
  ## The first line of the report without its numbers, and its place. Two runs with the same key have found the same.
  result = ""
  for line in splitLines(errors):
    if result.len > 0: return result & line
    if line.startsWith("{"): return line     # JSON has the place in the same line
    if line.contains("lengi: error"):      # colours may come first
      for c in line:
        if c notin {'0'..'9'}: result.add c
      result.add "\n"

proc failOption(t: Trial): string =
  let what = if t.kind == FailAlloc: "alloc" else: "call"
  result = (if t.andLater: "--fail-" & what & "s-from:" else: "--fail-" & what & ":") & $t.at

proc counted(found: Plan; kinds: set[FaultKind]): string =
  result = ""
  if FailAlloc in kinds:
    result = plural(found.seen[0], "allocation") & " at " & plural(found.places[0], "place")
  if FailCall in kinds:
    if result.len > 0: result.add " and "
    result.add plural(found.seen[1], "call") & " at " & plural(found.places[1], "place")

proc runFailures(p: Program; args: seq[string]; opts: Options; s: Settings): Ending =
  ## The first run fails nothing and counts the calls. Then one of them fails in each run, and after these runs each
  ## one fails together with all later ones. A run fails if lengi
  ## reports something. The exit code of the program says nothing, it may well end with 1 when it has no memory.
  const
    Runs = 1000
    Seconds = 60
  if not keepInput(): return refuse("cannot keep the input for several runs")
  parseAll p
  var mine = opts
  if mine.style.color == AutoColor: mine.style.color = if useColor(AutoColor): AlwaysColor else: NoColor
  if not sharePlaces(mine.faults): return refuse("cannot share memory with the runs")
  mine.faults.on = true
  var kinds: set[FaultKind] = {}
  if s.failAllocs: kinds.incl FailAlloc
  if s.failCalls: kinds.incl FailCall
  var c = default(Capture)
  result = Ending(code: 0, finding: NothingFound)
  var late = false
  let before = ticks(getMonoTime())
  var problem = trialRun(p, args, mine, c, result, 0'i64, late)
  if problem.len > 0:
    close c
    return refuse(problem)
  showAll c
  close c
  var stop = passedStop()
  if stop != 0'i32: endBy stop
  if result.finding != NothingFound:
    stderr.write "lengi: the run without a failure ends with a report, no failure was tried\n"
    return
  let start = ticks(getMonoTime())
  let patience = 10'i64 * (start - before) + 5_000_000_000'i64    # a run with a failure may wait for ever
  let seconds = if s.limits.seconds >= 0: s.limits.seconds else: Seconds
  let limit = if s.limits.runs > 0: s.limits.runs else: Runs
  let found = plan(mine.faults, kinds, high(int))
  var trials: seq[Trial] = @[]
  for t in found.trials: trials.add t
  for t in found.trials: trials.add Trial(kind: t.kind, at: t.at, andLater: true)     # the memory stays full
  forget mine.faults
  var steps = 0'i64
  if mine.maxSteps == 0'i64:
    steps = 10'i64 * found.steps + 1_000_000'i64     # a program may ask for memory in a loop until it gets some
    mine.maxSteps = steps
  var keys: seq[string] = @[]
  var runs, failed, unsupported = 0
  var worst = NothingFound
  var timeUp = false
  for t in trials:
    if runs >= limit: break
    timeUp = seconds > 0 and ticks(getMonoTime()) - start >= int64(seconds) * 1_000_000_000'i64
    if timeUp: break
    mine.faults.allocs.failAt = if t.kind == FailAlloc: t.at else: 0
    mine.faults.calls.failAt = if t.kind == FailCall: t.at else: 0
    mine.faults.allocs.andLater = t.andLater
    mine.faults.calls.andLater = t.andLater
    var ending = default(Ending)
    problem = trialRun(p, args, mine, c, ending, patience, late)
    if problem.len > 0:
      close c
      return refuse(problem)
    inc runs
    stop = passedStop()
    let crashed = ending.finding == NothingFound and ending.code > 128 and not late
    if ending.finding == UnsupportedFound: inc unsupported
    elif ending.finding != NothingFound or crashed or late: inc failed
    if ending.finding != NothingFound or crashed or late or stop != 0'i32:
      let errors = errorsOf(c)
      let key = if late: "late\n" elif crashed: "exit code " & $ending.code & "\n" else: reportKey(errors)
      if keys.find(key) < 0 or stop != 0'i32:
        keys.add key
        stderr.write errors
        if crashed: stderr.write "lengi: the run ended with exit code " & $ending.code & "\n"
        if late:
          let waited = plural(int(patience div 1_000_000_000'i64), "second")
          stderr.write "lengi: the run did not end in " & waited & " and was stopped\n"
        var options = failOption(t)
        if steps > 0'i64 and errors.contains("step-limit"): options.add " --max-steps:" & $steps
        stderr.write "lengi: repeat with: lengi " & options & s.repeat.substr("lengi".len) & "\n"
      if ending.finding == ErrorFound or crashed or late: worst = ErrorFound
      elif worst != ErrorFound and (ending.finding == LeaksFound or worst == NothingFound): worst = ending.finding
    close c
    if stop != 0'i32: endBy stop
  var line = "lengi: " & counted(found, kinds) & ", " & plural(runs, "run") & " with a failure"
  if runs < trials.len:
    line.add " of " & $trials.len & (if timeUp: ", stopped after " & plural(seconds, "second") & ", see --time"
                                     else: ", see --runs")
  line.add ": " & $(runs - failed - unsupported) & " ok, " & $failed & " failed, " & $unsupported & " unsupported"
  if failed + unsupported > 0: line.add ", " & plural(keys.len, "different report")
  stderr.write line & "\n"
  if found.unnoted > 0:
    stderr.write "lengi: " & plural(found.unnoted, "call") & " at more places were left out, there are too many\n"
  if worst != NothingFound: result = endingWith(worst)

proc prepareC(target: string; s: Settings; dir: var string): string =
  ## Makes the folder of a program in C. Returns "" or the error message.
  var sources: seq[CFile] = @[]
  for file in @[target] & s.cFiles:
    if not fileExists(file): return "no file " & file
    sources.add CFile(path: wholePath(file), options: s.cOptions)
  let name = splitFile(target).name
  let cache = "nimcache/lengi/" & name & "-" & pathKey(target)
  dir = cache & "/c/" & name
  result = writeProgram(wholePath(cache), name, getEnv("CC", "cc"), sources)

proc prepareNim(target: string; s: Settings; dir: var string): string =
  ## Compiles a program in Nim 2 to C and makes the folder for it. Returns "" or the error message.
  if not fileExists(target): return "no file " & target
  let name = splitFile(target).name
  let cache = wholePath("nimcache/lengi/" & name & "-" & pathKey(target) & "-nim")
  try: createDir(paths.path(cache))
  except: return "cannot create the folder " & cache & " here, start lengi in a folder with write permission"
  let log = cache & "/compile.log"
  # `useMalloc` makes every request a block of its own. Without -f the list of the C files is not complete.
  let code = execShellCmd(quoteShell(s.nim) & " c -f --compileOnly --cc:gcc --lineDir:on --stackTrace:off --hints:off " &
    "-d:useMalloc -d:noSignalHandler -d:lengi" & s.compileOptions & " --nimcache:" & quoteShell(cache & "/nim") & " " &
    quoteShell(target) & " > " & quoteShell(log) & " 2>&1")
  if code != 0:
    try: stderr.write readFile(log)
    except: discard
    return if code == 126 or code == 127: "cannot run the compiler " & s.nim & ", name it with --nim:/path/to/nim/bin/nim"
           else: "could not compile " & target
  let description = try: readFile(cache & "/nim/" & name & ".json") except: ""
  let sources = nimSources(description)
  if sources.len == 0: return "the compiler " & s.nim & " made no list of C files for " & target
  dir = cache & "/c/" & name
  result = writeProgram(cache, name, getEnv("CC", "cc"), sources, libraryOf(sources))

proc runTarget(target: string; args: seq[string]; settings: Settings): Ending =
  var s = settings
  var dir = target
  if s.isNim and target.endsWith(".nim"):
    let problem = prepareNim(target, s, dir)
    if problem.len > 0: return refuse(problem)
  elif target.endsWith(".nim"):
    if not fileExists(target): return refuse("no file " & target)
    let problem = compile(target, s.compiler, s.compileOptions, s.opts.hooks, s.opts.laws, s.opts.exclusive, dir)
    if problem.len > 0: return refuse(problem)
  elif target.endsWith(".c"):
    let problem = prepareC(target, s, dir)
    if problem.len > 0: return refuse(problem)
  if isCProgram(dir) and (s.opts.hooks or s.opts.exclusive or s.opts.laws):
    return refuse("--hooks, --laws and --exclusive are for programs in Nimony")
  if (s.opts.exclusive or s.opts.laws) and not hasSources(dir & "/../.."):
    let option = if s.opts.laws: "--laws" else: "--exclusive"
    return refuse(option & " needs the files *.s.nif of the compiler two folders above " & dir)
  if s.repeat.len == 0 and (s.fuzzing or s.inputs.len > 0 or s.failAllocs or s.failCalls):
    s.repeat = commandLine(s, args)
  if s.fuzzing and s.answer < 0'i32:
    s.answer = hostMemoryFile()
    if s.answer < 0'i32: return refuse("cannot keep the input")
    let pid = cFork()
    if pid < 0'i32: return refuse("cannot start a process for the search")
    if pid > 0'i32: return endSearch(pid, args[0], s)
  var named = args
  if s.name.len == 0:
    let start = launcher(target, dir, s.opts.restart.options)
    if start.len > 0: named[0] = start
  if s.sandbox: return refuse(enterSandbox(target, dir, named, s))
  let p = newProgram()
  let isC = isCProgram(dir)
  let problem = if isC: loadCProgram(p, dir) else: loadProgram(p, dir)
  if problem.len > 0:
    if fileExists(target & ".nim"): return refuse("no folder " & target & ", for the program use " & target & ".nim")
    return refuse(problem)
  if not isC: loadCFiles p, dir
  let early = constructorOf(p)
  if early.len > 0: return refuse("unsupported: the C function " & early & " that runs before the program starts")
  askHeaders p, dir, isKnownConstant
  var opts = s.opts
  opts.restart.dir = wholePath(dir)
  opts.restart.options.add "--program-name:" & named[0]
  if opts.orders.mode == Explore:
    if not keepInput(): return refuse("cannot keep the input for several runs")
    if opts.maxSteps == 0'i64: opts.maxSteps = 20_000_000'i64
    if opts.style.color == AutoColor: opts.style.color = if useColor(AutoColor): AlwaysColor else: NoColor
  if s.fuzzing: result = runFuzzer(p, named, opts, s)
  elif s.inputs.len > 0: result = runInputs(p, named, opts, s)
  elif s.seeds > 0: result = runSeeds(p, named, opts, s.seeds)
  elif s.failAllocs or s.failCalls: result = runFailures(p, named, opts, s)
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

proc knownReport(file: string): string =
  ## The kind in a line `# lengi: known KIND` among the comment lines at the start of the program, or "".
  const Mark = "# lengi: known "
  result = ""
  let text = try: readFile(file) except: ""
  for line in text.splitLines():
    if line.startsWith(Mark):
      let words = line.substr(Mark.len).splitWhitespace()
      return if words.len > 0: words[0].strip(chars = {',', '.', ':', ';'}) else: ""
    if line.len > 0 and not line.startsWith("#"): return

proc hasReport(errors, kind: string): bool =
  for line in errors.splitLines():
    if line.startsWith("lengi: error: " & kind & ":") or line.startsWith("{\"kind\":\"" & kind & "\""): return true
  result = false

proc runTests(folder: string; settings: Settings): int =
  var files: seq[string] = @[]
  let unreadable = testFiles(folder, files)
  if unreadable.len > 0: return complain(unreadable)
  var s = settings
  if s.opts.style.color == AutoColor: s.opts.style.color = if useColor(AutoColor): AlwaysColor else: NoColor
  openNull 0'i32, 0'i32
  s.linesElsewhere = s.opts.coverage != NoLines
  var failed, unsupported, known = 0
  for file in files:
    stdout.write printable(file) & ": "
    flushFile stdout
    var c = default(Capture)
    var ending = default(Ending)
    var problem = startCapture(c)
    if problem.len == 0 and c.pid == 0'i32: leaveCapture runTarget(file, @[file], s)
    if problem.len == 0: problem = endCapture(c, ending)
    if problem.len > 0:
      close c
      return complain(problem)
    let stop = passedStop()
    if stop != 0'i32: ending = Ending(code: 128 + int(stop), finding: NothingFound)
    var expected = knownReport(file)
    if expected == "leak" and not s.opts.leaks or expected == "broken-hook" and not s.opts.hooks or
        expected == "broken-law" and not s.opts.laws: expected = ""
    let isKnown = expected.len > 0 and hasReport(errorsOf(c), expected)
    let isGone = expected.len > 0 and not isKnown and ending.finding != UnsupportedFound
    stdout.write (if isKnown: "known " & expected
                  elif isGone: "no " & expected & " report, correct the line `# lengi: known`"
                  else:
                    case ending.finding
                    of ErrorFound: "error"
                    of LeaksFound: "leak"
                    of UnsupportedFound: "unsupported"
                    of NothingFound: (if ending.code == 0: "ok" else: "exit code " & $ending.code)) & "\n"
    flushFile stdout
    if ending.code != 0 and not isKnown: showAll c
    if stop != 0'i32: endBy stop
    if isKnown: inc known
    elif ending.finding == UnsupportedFound: inc unsupported
    elif ending.code != 0 or isGone: inc failed
    close c
  stdout.write plural(files.len, "program") & ": " &
    $(files.len - failed - unsupported - known) & " ok, " & (if known > 0: $known & " known, " else: "") & $failed &
    " failed, " & $unsupported & " unsupported\n"
  result = if failed > 0: 101 elif unsupported > 0: 103 else: 0

proc isForWholeRun(option: string): bool =
  ## Not for a program that the tested one starts.
  result = false
  for name in ["--many-seeds:", "--coverage", "--sandbox", "--verdict:", "--inputs:", "--time:", "--runs:", "--repeat:", "--answer:",
               "--again", "--program-name:", "--c-file:", "--c-option:", "--all-orders", "--max-switches:", "--outcomes", "--order:", "--fail-"]:
    if option.startsWith(name): return true

proc main(): int =
  var s = Settings(opts: Options(leaks: false, track: Track(heapBlock: 0, name: "", offset: -1), costs: false, coverage: NoLines,
                                 hooks: false, laws: false, exclusive: false, arrayBounds: false, maxSteps: 0'i64, seed: 0, maxHeap: 0,
                                 faults: noFaults(),
                                 style: Style(json: false, color: AutoColor),
                                 restart: Restart(options: @[], dir: "", isAgain: false),
                                 orders: OrderSettings(mode: Off, seconds: 60, bound: -1, outcomes: false, plan: "")),
                   seeds: 0, compiler: getEnv("NIMONY", "nimony"), compileOptions: "", cFiles: @[], cOptions: @[],
                   isNim: false, nim: getEnv("NIM", "nim"),
                   sandbox: false,
                   writable: "", name: "", linesElsewhere: false, passed: @[], inputs: "",
                   limits: Limits(seconds: -1, runs: 0), fuzzing: false, failAllocs: false, failCalls: false,
                   answer: -1'i32, repeat: "",
                   help: false, version: false)
  var targets: seq[string] = @[]
  var testing = false
  for i in 1 .. paramCount():
    let a = paramStr(i)
    if a.startsWith("-") and (testing or targets.len == 0):
      if not parseOption(a, s): return complain("cannot use the option " & a & ", see lengi --help")
      if not isForWholeRun(a): s.opts.restart.options.add a
    elif a == "test" and targets.len == 0 and not (testing or s.fuzzing): testing = true
    elif a == "nim" and targets.len == 0 and not s.isNim: s.isNim = true
    elif a == "fuzz" and targets.len == 0 and not (testing or s.fuzzing): s.fuzzing = true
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
  when defined(macosx):
    if s.fuzzing or s.inputs.len > 0: return complain("--inputs and lengi fuzz are not supported on macOS")
  if testing and (s.fuzzing or s.inputs.len > 0) or s.seeds > 0 and (s.fuzzing or s.inputs.len > 0):
    return complain("--inputs and fuzz cannot be used with test or --many-seeds")
  if s.opts.costs and (s.fuzzing or s.inputs.len > 0): return complain("--costs cannot be used with --inputs or fuzz")
  if s.opts.coverage == AllLines:
    if s.fuzzing or s.inputs.len > 0 or s.failAllocs or s.failCalls or s.opts.hooks or s.opts.orders.mode != Off:
      return complain("--coverage cannot be used with --inputs, --fail-allocs, --fail-calls, --hooks, --all-orders, " &
        "--order or fuzz")
    if not s.linesElsewhere:
      let file = hostMemoryFile()
      if file < 0'i32: return complain("cannot keep the lines that ran")
      keepLines file
  if not (s.fuzzing or s.failAllocs or s.failCalls) and (s.limits.seconds >= 0 or s.limits.runs > 0):
    return complain("--time and --runs are for fuzz, --fail-allocs and --fail-calls")
  if s.fuzzing and not s.sandbox and s.answer < 0'i32:
    s.sandbox = sandboxProblem("").len == 0
    if not s.sandbox: stderr.write "lengi: there is no sandbox here, the program can change files\n"
  if s.opts.costs and tracks(s.opts.track):
    return complain("--costs and --track cannot be used together")
  if s.opts.hooks and (s.opts.costs or tracks(s.opts.track) or s.fuzzing or s.inputs.len > 0 or s.opts.orders.mode != Off):
    return complain("--hooks cannot be used with --costs, --track, --inputs, --all-orders, --order or fuzz")
  if s.opts.laws and (s.opts.costs or tracks(s.opts.track) or s.fuzzing or s.inputs.len > 0 or
      s.opts.orders.mode != Off or s.opts.exclusive):
    return complain("--laws cannot be used with --costs, --track, --inputs, --all-orders, --order, --exclusive or fuzz")
  if s.opts.exclusive and (s.opts.hooks or s.opts.costs or tracks(s.opts.track) or s.fuzzing or s.inputs.len > 0 or
      s.opts.orders.mode != Off):
    return complain("--exclusive cannot be used with --hooks, --laws, --costs, --track, --inputs, --all-orders, --order " &
      "or fuzz")
  if s.sandbox:
    let problem = sandboxProblem(s.writable)
    if problem.len > 0: return complain(problem)
  if s.opts.orders.mode == Off and (s.opts.orders.outcomes or s.opts.orders.bound >= 0):
    return complain("--outcomes and --max-switches need --all-orders")
  let failing = s.failAllocs or s.failCalls
  if failing and (s.seeds > 0 or s.fuzzing or s.inputs.len > 0 or s.opts.costs or tracks(s.opts.track)):
    return complain("--fail-allocs and --fail-calls cannot be used with --many-seeds, --inputs, --costs, --track " &
                    "or fuzz")
  if failing and s.opts.faults.on:
    return complain("--fail-allocs and --fail-calls choose the call that fails, leave out the option for one call")
  if (failing or s.opts.faults.on) and (s.opts.hooks or s.opts.laws or s.opts.orders.mode != Off):
    return complain("a call that fails cannot be combined with --hooks, --laws, --all-orders or --order")
  if s.opts.orders.mode != Off and (s.seeds > 0 or s.opts.maxHeap > 0):
    return complain("--all-orders and --order cannot be combined with --many-seeds or --max-heap")
  if s.opts.orders.mode != Off and (s.fuzzing or s.inputs.len > 0):
    return complain("--all-orders and --order cannot be combined with --inputs or fuzz")
  if s.opts.orders.mode == Explore and s.opts.costs:
    return complain("--costs cannot be used with --all-orders, use it with --order for one of them")
  let target = targets[0]
  if s.name.len > 0: targets[0] = s.name
  let prints = s.opts.coverage == AllLines and not s.linesElsewhere
  if testing:
    result = runTests(target, s)
    if prints: printCoverage s.opts.style
    return
  let ending = runTarget(target, targets, s)
  if prints: printCoverage s.opts.style
  writeVerdict ending
  result = ending.code

quit main()
