## Runs programs three ways, as a default build, a release build and in lengi, and compares the output and exit code.
##
## lengi reads the files of the default build, which is why that one uses mimalloc. The release build has all
## optimizations of Nimony, but -O3 of GCC only for every fourth seed, because that takes half of the time. Every third
## program is split into three modules.
##
## Kinds of results:
## - same: no difference, exit code 0, and every object with a hook was destroyed once
## - leak: no difference, but `live` at the end is not 0
## - differ:release, differ:lengi, differ:default, differ:all: the run that is not like the others
## - crash:CODE: all three runs end with the same exit code, and it is not 0
## - use-after-free and the other kinds of lengi, with "error:" or "unsupported:" in front: lengi stopped the program
## - compiler-crash: the compiler stops with an exception
## - bad-c: the C compiler rejects what Nimony wrote
## - no-build: the default build works, the release build does not
## - invalid: the compiler rejects the program. A few percent break a rule of the borrow checker.
## - timeout: one of the runs took too long
import std / [syncio, strutils, os, dirs, paths, monotimes]
import routines

type
  Build = enum Default, Release, Lengi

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
  MaxMemory = 4_000_000         ## in KB, for a compiled program

proc content(path: string): string =
  try: result = readFile(path)
  except: result = ""

proc save(path, text: string) =
  try: writeFile(path, text)
  except: stderr.write "gen: cannot write " & path & "\n"

proc run(t: Tools; command: string; seconds: int; limit = false): Outcome =
  ## The command starts in the work folder with the lowest priority.
  let log = t.work & "/output.txt"
  let limits = if limit: "ulimit -v " & $MaxMemory & "; " else: ""
  let inner = "ulimit -c 0; " & limits & "exec " & command
  let line = "cd " & quoteShell(t.work) & " && { timeout -s KILL " & $seconds & " nice -n 19 sh -c " &
             quoteShell(inner) & "; } > " & quoteShell(log) & " 2>&1"
  let code = execShellCmd(line)
  result = Outcome(state: (if code == 137: TimedOut else: code), output: content(log))

proc options(build: Build; seed: int): string =
  if build == Default: " -d:useMimalloc" elif seed mod 4 == 0: " -d:release" else: " -d:release --passC:-O1"

proc one(t: Tools; build: Build; name: string; seed: int): Outcome =
  ## Builds and runs the main file `name`. Lengi has to come after Default.
  if build == Lengi:
    result = t.run(quoteShell(t.lengi) & " default/c/" & name.substr(0, 2) & "*", 3 * t.seconds)
  else:
    let folder = if build == Default: "default" else: "release"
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

proc verdict(d, r, l: Outcome): string =
  if d.state == TimedOut or r.state == TimedOut or l.state == TimedOut: result = "timeout"
  elif r.state == NotCompiled: result = "no-build"
  elif l.state == 101 or l.state == 103: result = lengiError(l.output)
  elif same(d, r) and same(d, l):
    if d.state != 0: result = "crash:" & $d.state
    elif d.output.strip.endsWith("live 0"): result = "same"
    else: result = "leak"
  elif same(d, l): result = "differ:release"
  elif same(d, r): result = "differ:lengi"
  elif same(r, l): result = "differ:default"
  else: result = "differ:all"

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
  let d = t.one(Default, name, seed)
  var r = d
  var l = d
  if d.state == NotCompiled:
    result = rejection(d.output)
  else:
    r = t.one(Release, name, seed)
    l = t.one(Lengi, name, seed)
    result = verdict(d, r, l)
  if result != "same":
    save prefix & ".nim", joined(p)
    save prefix & ".default.txt", d.output & "\n--- " & $d.state & "\n"
    if d.state != NotCompiled:
      save prefix & ".release.txt", r.output & "\n--- " & $r.state & "\n"
      save prefix & ".lengi.txt", l.output & "\n--- " & $l.state & "\n"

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
