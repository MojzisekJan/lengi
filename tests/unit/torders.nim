## Tests of --all-orders. Run it in the root folder of the project, after `build.sh`.
##
## The number of orders of the first programs is known from counting by hand. After that random small programs run
## twice, with the reduction and as all orders one by one, and must have the same results. An argument is the number of
## random programs, a second one the number of the first.

import std / [syncio, os, envvars, strutils, algorithm, cmdline, dirs, paths]

const
  Work = "nimcache/torders"
  Program = "tests/unit/programs/orders.nim"
  Every = "--max-switches:1000000"

{.feature: "assumeSync".}

var errors = 0

type Result = object
  code: int
  lines: seq[string]     ## of lengi, on stderr
  text: string

proc contents(file: string): string =
  result = ""
  try: result = readFile(file)
  except: discard

proc start(options, arguments: string): Result =
  let command = "bin/lengi --color:never " & options & " " & arguments & " >" & Work & "/out 2>" & Work &
    "/err </dev/null"
  result = Result(code: execShellCmd(command), lines: @[], text: "")
  try:
    result.text = readFile(Work & "/err")
    for line in splitLines(result.text):
      if line.startsWith("lengi: "): result.lines.add line.substr(7)
  except: discard

var target = ""    ## the folder with the Leng files of `Program`

proc prepare() =
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  discard execShellCmd("rm -rf " & Work & "/c; mkdir -p " & Work)
  if execShellCmd(nimony & " c -d:useMimalloc --nimcache:" & Work & " " & Program & " >" & Work & "/log 2>&1") != 0:
    quit "torders: cannot compile " & Program
  try:
    for kind, path in walkDir(paths.path(Work & "/c")):
      if kind == pcDir and fileExists($path & "/" & splitFile($path).name & ".c.nif"): target = $path
  except: discard

proc scripts(threads: openArray[string]): string =
  result = target
  for t in threads: result.add " " & quoteShell(t)

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "torders: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc count(r: Result): string =
  ## "all 6" from the last line.
  result = ""
  for line in r.lines:
    if line.contains("order") and line.contains("tried"):
      result = if line.startsWith("the only order"): "1"
               elif line.startsWith("all "): split(line, ' ')[1]
               else: "not all"

proc outcomes(r: Result): seq[string] =
  ## What the program printed or the kind of the error, each once.
  result = @[]
  var i = 0
  let lines = splitLines(r.text)
  while i < lines.len:
    let at = lines[i].find(" --order:")
    if lines[i].startsWith("lengi: ") and at >= 0 and lines[i].contains(", for example"):
      var text = lines[i].substr(lines[i].find(": ", at) + 2)
      let isError = text.startsWith("lengi: error: ")
      if isError: text = "error"
      inc i
      while i < lines.len and not lines[i].startsWith("lengi: "):
        if not isError and lines[i].len > 0: text.add " | " & lines[i]
        inc i
      if result.find(text) < 0: result.add text
    else: inc i
  sort result

proc compare(threads: openArray[string]): bool =
  ## False when the program has too many orders for the comparison.
  let program = scripts(threads)
  let all = start("--all-orders:6 --outcomes " & Every, program)
  if count(all) == "not all" or count(all) == "": return false
  let reduced = start("--all-orders:6 --outcomes", program)
  check "results of" & program.substr(target.len), join(outcomes(reduced), "\n") & "\n" & (
    if count(reduced) in ["", "not all"]: "not all" else: "all"), join(outcomes(all), "\n") & "\nall"
  echo count(all), " ", count(reduced), " ", outcomes(all).len, program.substr(target.len)
  flushFile stdout
  result = true

proc known(what: string; threads: openArray[string]; reduced, every: int; results: string) =
  let program = scripts(threads)
  let r = start("--all-orders --outcomes", program)
  if reduced > 0: check "orders of " & what, count(r), $reduced
  if every > 0: check "every order of " & what, count(start("--all-orders --outcomes " & Every, program)), $every
  if results.len > 0: check "results of " & what, join(outcomes(r), "\n"), results

proc interleavings(a, b: int; bound = 1000000): int =
  ## Of the main thread, which creates the second thread, joins the first one and joins the second one, and two threads
  ## with `a` and `b` steps that end with one more. The first thread is there from the start. `bound` is the number of
  ## switches away from a thread that could go on.
  proc go(main, x, y, a, b, last, left: int): int =
    if main == 3: return 1
    let ready = [main == 0 or main == 1 and x == a or main == 2 and y == b, x < a, main > 0 and y < b]
    result = 0
    for next in 0 .. 2:
      let price = if last >= 0 and next != last and ready[last]: 1 else: 0
      if ready[next] and price <= left:
        result += go(main + ord(next == 0), x + ord(next == 1), y + ord(next == 2), a, b, next, left - price)
  result = go(0, 0, 0, a + 1, b + 1, -1, bound)

proc bounded() =
  ## The search with a small limit on switches finds exactly the orders within it.
  for (steps, n) in [("n", 1), ("nn", 2), ("nnn", 3)]:
    for bound in 0 .. 3:
      let r = start("--all-orders --outcomes --max-switches:" & $bound, scripts([steps, steps]))
      check $n & " steps each, " & $bound & " switches", count(r), $interleavings(n, n, bound)

proc known() =
  known "no step", ["", ""], 1, interleavings(0, 0), ""
  known "one step each", ["n", "n"], 1, interleavings(1, 1), ""
  known "two steps each", ["nn", "nn"], 1, interleavings(2, 2), ""
  known "three steps each", ["nnn", "nnn"], 1, interleavings(3, 3), ""
  known "two stores", ["sxr1", "sxr2"], 2, interleavings(1, 1), "exit code 0 |   1000\nexit code 0 |   2000"
  known "two stores between other steps", ["nsxr1n", "nsxr2n"], 2, interleavings(3, 3), ""
  known "a store and a load, no older value", ["sxs1", "lxs"], 2, interleavings(1, 1), ""
  known "a store and a relaxed load", ["sxr1", "lxr"], 3, 0, ""
  known "two critical sections", ["(q)", "(q)"], 2, 0, "exit code 0 |   0002"
  known "three critical sections", ["(q)", "(q)", "(q)"], 6, 0, "exit code 0 |    0003"
  known "store buffering, sequentially consistent", ["sxs1lys", "sys1lxs"], 3, interleavings(2, 2),
    "exit code 0 | 0 1 1100\nexit code 0 | 1 0 1100\nexit code 0 | 1 1 1100"
  known "store buffering, relaxed", ["sxr1lyr", "syr1lxr"], 8, 0,
    "exit code 0 | 0 0 1100\nexit code 0 | 0 1 1100\nexit code 0 | 1 0 1100\nexit code 0 | 1 1 1100"
  known "message passing", ["sxr1sya1", "lyalxr"], 0, 0,
    "exit code 0 |  00 1100\nexit code 0 |  01 1100\nexit code 0 |  11 1100"
  known "message passing, relaxed", ["sxr1syr1", "lyrlxr"], 0, 0,
    "exit code 0 |  00 1100\nexit code 0 |  01 1100\nexit code 0 |  10 1100\nexit code 0 |  11 1100"
  known "lost update", ["lxssxs1", "lxssxs1"], 6, interleavings(2, 2), ""
  known "lost update, relaxed", ["lxrsxr1", "lxrsxr1"], 6, 0, ""
  known "an error hides the rest of a thread", ["sxr1ky0", "nnsys1"], 0, 0, "error\nexit code 0 |   1100"
  known "atomic update", ["axr1", "axr1"], 2, 0, "exit code 0 | 0 1 2000\nexit code 0 | 1 0 2000"

proc handOver() =
  ## A lock that another thread than its owner releases, perhaps before anybody has it.
  known "a lock that another thread releases", ["(", ")"], 2, 0, "error\nexit code 0 |   0000"
  for threads in [@["(q", ")"], @["(q)", ")"], @["(", ")", ")"], @["(q", ")(q)"], @["(lxs)", ")sxs1"],
                  @["(sxs1)", ")(lxs)"]]:
    if not compare(threads): check "orders of " & join(threads, " "), "too many", ""

proc startOf(r: Result): string =
  ## The exit code and the first line without the numbers of an order.
  result = $r.code & " "
  if r.lines.len > 0: result.add split(r.lines[0], ':')[0]

proc limits() =
  ## The output says it when something was left out.
  let many = scripts(["sxr1sxr2sxr1sxr2", "sxr1sxr2sxr1sxr2", "sxr1sxr2sxr1sxr2"])
  let r = start("--all-orders:1", many)
  check "time limit", $r.code & " " & count(r), "104 not all"
  # The limit of steps comes before there are threads, in the middle of some orders, or not at all.
  var cutOff = 0
  for steps in countup(20, 1500, 40):
    let r = start("--all-orders --max-steps:" & $steps, scripts(["nnnn", "sxr2"]))
    if r.code == 104 and count(r) == "not all": inc cutOff
    elif r.code != 101 and not (r.code == 0 and count(r) == "1"):
      check "limit of " & $steps & " steps", $r.code & " " & count(r), "101 or 104"
  check "a limit cuts orders off", $(cutOff > 0), "true"
  check "older stores", $start("--all-orders:1 --max-switches:0", scripts(["sxr1sxr2sxr1sxr2sxr1sxr2sxr1sxr2sxr1sxr2" &
    "sxr1sxr2sxr1sxr2sxr1sxr2sxr1sxr2sxr1sxr2", "lxr"])).text.contains("not covered: atomic values older"), "true"
  check "option without --all-orders", startOf(start("--outcomes", many)),
    "2 --outcomes and --max-switches need --all-orders"
  let failing = scripts(["sxs1", "kx1"])
  let found = start("--all-orders", failing)
  check "an order that fails", $found.code, "101"
  let order = split(split(found.text, "--order:")[^1], '\n')[0]
  let again = start("--order:" & order, failing)
  check "the same order again", $again.code & again.text, "101" & found.text.substr(found.text.find('\n') + 1)
  let json = start("--all-orders --format:json", failing)
  check "the order in JSON", $json.text.contains("\"order\":\"" & order & "\""), "true"
  let jsonAgain = start("--format:json --order:" & order, failing)
  check "the same report in JSON", $jsonAgain.code & jsonAgain.text,
    "101" & json.text.substr(json.text.find('\n') + 1)
  check "--costs", startOf(start("--all-orders --costs", many)),
    "2 --costs cannot be used with --all-orders, use it with --order for one of them"
  check "--costs of one order", startOf(start("--order:first --costs", many)), "0 costs of the heap blocks by line"
  when not defined(macosx):
    check "--inputs", startOf(start("--all-orders --inputs:tests/unit/inputs", many)),
      "2 --all-orders and --order cannot be combined with --inputs or fuzz"
  discard execShellCmd("bin/lengi --color:never --all-orders:20 " & many & " >" & Work & "/out 2>" & Work &
                       "/err </dev/null & sleep 1; kill $!; wait $!")
  check "SIGTERM", $contents(Work & "/err").contains("lengi: stopped during order "), "true"

# --- random programs

var random = 0'u64

proc below(n: int): int =
  random = random * 6364136223846793005'u64 + 1442695040888963407'u64
  result = int((random shr 33'u64) mod uint64(n))

proc oneOf(s: string): string = $s[below(s.len)]

proc step(kinds: string): string =
  let v = oneOf("xy")
  let order = oneOf("ras")
  let kind = oneOf(kinds)
  case kind
  of "l": "l" & v & order
  of "s", "e", "a": kind & v & order & oneOf("12")
  of "c", "w": kind & v & order & oneOf("01") & oneOf("12")
  of "(": "(" & (if below(2) == 0: "q" else: "p" & step("lsa")) & ")"
  of "t": "t" & step("lsa") & "u"
  of "k": "k" & v & oneOf("01")
  of "W": "(W)"
  of "<": "("
  of ">": ")"
  else: kind

proc randomThread(kinds: string; steps: int): string =
  result = ""
  for _ in 0 ..< steps: result.add step(kinds)

proc randomPrograms(first, n: int) =
  var compared = 0
  for i in first ..< first + n:
    random = uint64(i) * 0x9e3779b97f4a7c15'u64
    const Kinds = ["ls", "lsf", "lseac", "lsacwf", "ls(q", "(tlsS", "lsW(SB", "lsW(BB", "eac", "lso", "lsk", "ks",
                   "<>", "<>q(", "<>ls"]
    let kinds = Kinds[below(Kinds.len)]
    var threads: seq[string] = @[]
    if below(3) == 0:
      for _ in 0 .. 2: threads.add randomThread(kinds, 1)
      if below(2) == 0: threads[below(3)].add step(kinds)
    else:
      for _ in 0 .. 1: threads.add randomThread(kinds, 1 + below(3))
    if compare(threads): inc compared
  echo compared, " of ", n, " random programs compared"

proc argument(i, default: int): int =
  result = default
  if paramCount() >= i:
    try: result = parseInt(paramStr(i))
    except: discard

prepare()
known()
bounded()
handOver()
limits()
randomPrograms(argument(2, 1), argument(1, 30))
echo "torders: ", errors, " errors"
if errors > 0: quit 1
