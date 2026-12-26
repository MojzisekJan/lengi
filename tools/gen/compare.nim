## Runs programs six ways and compares the output and exit code: a default build with each of the two allocators, both of
## them in lengi, a build with -d:release and one with -d:danger.
##
## lengi reads the files of the default builds. For even seeds the release build has mimalloc and the danger build the
## default allocator, for odd seeds it is the other way round. Both have all optimizations of Nimony, but -O3 of GCC only
## for every fourth seed, because that takes half of the time. Every third program is split into three modules.
##
## Kinds of results:
## - same: no difference, exit code 0, and every object with a hook was destroyed once
## - leak: no difference, but `live` at the end is not 0
## - differ:NAME,...: the runs that are not like the first one, or differ:mimalloc if all others agree
## - crash:CODE: all runs end with the same exit code, and it is not 0
## - use-after-free and the other kinds of lengi, with "error:" or "unsupported:" in front: lengi stopped the program
## - compiler-crash: the compiler stops with an exception
## - bad-c: the C compiler rejects what Nimony wrote
## - no-build:NAME: the default build with mimalloc works, this one does not
## - invalid: the compiler rejects the program. A few percent break a rule of the borrow checker.
## - timeout: one of the runs took too long
import std / [syncio, strutils, os, dirs, paths, monotimes]
import routines

type
  Build = enum
    Mimalloc = "mimalloc", Heap = "heap", Release = "release", Danger = "danger",
    Lengi = "lengi", LengiHeap = "lengi-heap"

  Tools* = object
    nimony*, lengi*: string     ## absolute paths
    work*: string               ## folder for the builds, absolute
    seconds*: int               ## limit for one run

  Outcome = object
    state: int                  ## the exit code, or one of the two below
    output: string

const
  TimedOut = -1
  NotCompiled = -2
  MaxMemory = 4_000_000         ## in KB, for a compiled program, macOS has no such limit
  Killed = when defined(macosx): 142 else: 137        ## the exit code after too much time
  Limited = when defined(macosx): "perl -e 'alarm shift; exec @ARGV' " else: "timeout -s KILL "

proc content(path: string): string =
  try: result = readFile(path)
  except: result = ""

proc save(path, text: string) =
  try: writeFile(path, text)
  except: stderr.write "gen: cannot write " & path & "\n"

proc run(t: Tools; command: string; seconds: int; limit = false): Outcome =
  ## The command starts in the work folder with the lowest priority.
  let log = t.work & "/output.txt"
  let limits = if limit: "ulimit -v " & $MaxMemory & " 2>/dev/null; " else: ""
  let inner = "ulimit -c 0; " & limits & "exec " & command
  let line = "cd " & quoteShell(t.work) & " && { " & Limited & $seconds & " nice -n 19 sh -c " &
             quoteShell(inner) & "; } > " & quoteShell(log) & " 2>&1"
  let code = execShellCmd(line)
  result = Outcome(state: (if code == Killed: TimedOut else: code), output: content(log))

proc options(build: Build; seed: int): string =
  let even = seed mod 2 == 0
  result = ""
  if build == Release: result = " -d:release"
  elif build == Danger: result = " -d:danger"
  if build == Mimalloc or (build == Release and even) or (build == Danger and not even): result.add " -d:useMimalloc"
  if build in {Release, Danger} and seed mod 4 >= 2: result.add " --passC:-O1"

proc one(t: Tools; build: Build; name: string; seed: int): Outcome =
  ## Builds and runs the main file `name`. Lengi reads the files of a build before it.
  if build in {Lengi, LengiHeap}:
    let folder = if build == Lengi: "mimalloc" else: "heap"
    result = t.run(quoteShell(t.lengi) & " " & folder & "/c/" & name.substr(0, 2) & "*", 3 * t.seconds)
  else:
    let folder = $build
    let file = folder & ".exe"
    let command = "rm -f " & file & " && " & quoteShell(t.nimony) & " c" & options(build, seed) &
                  " --nimcache:" & folder & " -o:" & file & " " & name & ".nim"
    result = t.run("sh -c " & quoteShell(command), 120)
    if result.state != 0: result.state = NotCompiled
    else: result = t.run("./" & file, t.seconds, true)

proc same(a, b: Outcome): bool = a.state == b.state and a.output == b.output

proc lengiError(output: string): string =
  ## The word behind `lengi: error: ` or `lengi: `.
  result = "?"
  for line in splitLines(output):
    if line.startsWith("lengi: "):
      let parts = line.split(':')
      if parts.len > 2: return strip(parts[1]) & ":" & strip(parts[2])

proc verdict(runs: array[Build, Outcome]): string =
  for b in Mimalloc .. LengiHeap:
    if runs[b].state == NotCompiled: return "no-build:" & $b
  for b in Mimalloc .. LengiHeap:
    if runs[b].state == TimedOut: return "timeout"
  for b in [Lengi, LengiHeap]:
    if runs[b].state == 101 or runs[b].state == 103: return lengiError(runs[b].output)
  let first = runs[Mimalloc]
  var others = ""
  var count = 0
  for b in Heap .. LengiHeap:
    if not same(first, runs[b]):
      others.add (if count > 0: "," else: "") & $b
      inc count
  var agree = true
  for b in Release .. LengiHeap:
    if not same(runs[Heap], runs[b]): agree = false
  if count > 0: result = "differ:" & (if agree: "mimalloc" else: others)
  elif first.state != 0: result = "crash:" & $first.state
  elif first.output.strip.endsWith("live 0"): result = "same"
  else: result = "leak"

proc writeModules*(p: Program; folder: string) =
  let parts = modules(p)
  save folder & "/base.nim", parts.base
  save folder & "/routines.nim", parts.routines
  save folder & "/split.nim", parts.main

proc rejection(output: string): string =
  ## Why the default build failed.
  for sign in ["unhandled exception", "No stack traceback", "SIGSEGV"]:
    if output.contains(sign): return "compiler-crash"
  result = if output.contains(".c:") and output.contains(" error: "): "bad-c" else: "invalid"

proc compareOne(t: Tools; p: Program; seed: int; prefix: string): string =
  ## The kind of the result. Keeps the program and the outputs in files that start with `prefix` if it is not "same".
  let name = if seed mod 3 == 0: "split" else: "whole"
  if name == "split": writeModules p, t.work
  else: save t.work & "/whole.nim", joined(p)
  let first = t.one(Mimalloc, name, seed)
  var runs = default(array[Build, Outcome])
  runs[Mimalloc] = first
  let built = first.state != NotCompiled
  if built:
    for b in Heap .. LengiHeap:
      if b != LengiHeap or runs[Heap].state != NotCompiled: runs[b] = t.one(b, name, seed)
    result = verdict(runs)
  else: result = rejection(first.output)
  if result != "same":
    save prefix & ".nim", joined(p)
    for b in Mimalloc .. LengiHeap:
      if built or b == Mimalloc: save prefix & "." & $b & ".txt", runs[b].output & "\n--- " & $runs[b].state & "\n"

proc append(path, line: string) =
  var f: File
  if open(f, path, fmAppend):
    f.write line & "\n"
    close f
  else: stderr.write "gen: cannot write " & path & "\n"

proc compare*(t: Tools; first, last, size, maxTime: int; without: seq[string]; folder: string): int =
  ## Compares the seeds that `folder`/results.tsv does not have yet and adds a line for each.
  try:
    createDir path(folder)
    createDir path(t.work)
  except:
    stderr.write "gen: cannot make " & folder & " or " & t.work & "\n"
    return 2
  let results = folder & "/results.tsv"
  var done: seq[string] = @[]
  for line in splitLines(content(results)): done.add line.split('\t')[0]
  let start = getMonoTime()
  var counted = 0
  var differ = 0
  for seed in first .. last:
    if $seed in done: continue
    if maxTime > 0 and int((getMonoTime().ticks - start.ticks) div 1_000_000_000) >= maxTime: break
    let kind = t.compareOne(generate(uint64(seed), size, without), seed, folder & "/" & $seed)
    append results, $seed & "\t" & kind
    inc counted
    if kind != "same":
      inc differ
      echo seed, " ", kind
  echo counted, " programs, ", differ, " not the same"
  result = if differ > 0: 1 else: 0
