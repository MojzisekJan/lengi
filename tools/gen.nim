## Writes random valid Nimony programs whose output is fixed, to compare the builds of the compiler and lengi.
##
##   ./build.sh /path/to/nimony
##   compiler/bin/nimony c --nimcache:nimcache/gen -o:bin/gen tools/gen.nim
##   bin/gen --seed:7
##   bin/gen compare 1-300
##
## A difference points to a bug in the compiler or in lengi. gen/compare.nim explains the kinds of results.
import std / [syncio, cmdline, parseutils, strutils, paths]
import gen / [routines, compare]

const Usage = """gen --seed:N [options]
  Prints a program. The same options always give the same program.
  --modules:DIR   writes it as three modules, split.nim is the main file
gen compare A-B [options]
  Runs the programs with these seeds as a default, a release and a danger build and in lengi, with both allocators.
  Needs a Linux shell.

  --size:N        statements per routine, default 6
  --without:NAME,...
                  leaves out access, addr, closure, defer, distinct, generic, hook, iterator, kernel,
                  library, method, passive, raise, ref, set, table, template, variant
  --known-bugs    also write what the compiler is known to get wrong, see findings
Only for compare:
  --out:DIR       results.tsv and the programs that differ, default nimcache/gen-results
                  Seeds that are already in results.tsv are skipped.
  --max-time:N    stop after N seconds
  --run-time:N    limit for one run of a program in seconds, default 20, three times as much for lengi
  --nimony:FILE   default compiler/bin/nimony
  --lengi:FILE    default bin/lengi

Exit codes: 0 no difference, 1 some programs differ, 2 wrong usage."""

type Options = object
  seed, first, last, size, maxTime, runTime: int
  without: seq[string]
  modules, folder, nimony, lengi: string

proc number(s: string; dest: var int): bool = s.len > 0 and parseInt(s, dest) == s.len

proc value(arg, name: string; dest: var string): bool =
  result = arg.startsWith("--" & name & ":")
  if result: dest = arg.substr(name.len + 3)

proc seeds(s: string; o: var Options): bool =
  let parts = s.split('-')
  result = parts.len == 2 and number(parts[0], o.first) and number(parts[1], o.last)

proc option(arg: string; o: var Options): bool =
  var v = ""
  result = true
  if value(arg, "seed", v): result = number(v, o.seed)
  elif value(arg, "size", v): result = number(v, o.size) and o.size > 0
  elif value(arg, "max-time", v): result = number(v, o.maxTime)
  elif value(arg, "run-time", v): result = number(v, o.runTime) and o.runTime > 0
  elif value(arg, "without", v):
    for name in split(v, ','): o.without.add name
  elif arg == "--known-bugs": o.without.add "workaround"
  elif value(arg, "out", v): o.folder = v
  elif value(arg, "modules", v): o.modules = v
  elif value(arg, "nimony", v): o.nimony = v
  elif value(arg, "lengi", v): o.lengi = v
  else: result = false

proc absolute(file: string): string =
  result = file
  if not file.startsWith("/"):
    try: result = $getCurrentDir() & "/" & file
    except: discard

proc main(): int =
  var o = Options(seed: -1, first: -1, last: -1, size: 6, maxTime: 0, runTime: 20, without: @[], modules: "",
                  folder: "nimcache/gen-results", nimony: "compiler/bin/nimony", lengi: "bin/lengi")
  let comparing = paramCount() > 0 and paramStr(1) == "compare"
  var ok = true
  for i in (if comparing: 2 else: 1) .. paramCount():
    let arg = paramStr(i)
    if comparing and not arg.startsWith("--"): ok = ok and seeds(arg, o)
    else: ok = ok and option(arg, o)
  if not ok or (comparing and o.first < 0) or (not comparing and o.seed < 0):
    stderr.write Usage & "\n"
    return 2
  if comparing:
    let folder = absolute(o.folder)
    let tools = Tools(nimony: absolute(o.nimony), lengi: absolute(o.lengi), work: folder & "/work", seconds: o.runTime)
    result = compare(tools, o.first, o.last, o.size, o.maxTime, o.without, folder)
  else:
    let p = generate(uint64(o.seed), o.size, o.without)
    if o.modules.len > 0: writeModules p, absolute(o.modules)
    else: stdout.write joined(p)
    result = 0

quit main()
