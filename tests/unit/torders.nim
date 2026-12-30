## Tests of --all-orders. Run it in the root folder of the project, after `build.sh`.
##
## Without the reduction the number of orders of the first programs is known from counting. A store that is tried at two
## places among the stores to its variable doubles it. After that random small programs run
## twice, with the reduction and as all orders one by one, and must have the same results. An argument is the number of
## random programs, a second one the number of the first.

import std / [syncio, os, strutils, algorithm, cmdline]
import runorders

{.feature: "assumeSync".}

proc compare(threads: openArray[string]): bool =
  ## False when the program has too many orders for the comparison.
  let program = scripts(threads)
  let all = start("--all-orders:6 --outcomes " & Every, program)
  if count(all) == "not all" or count(all) == "": return false
  let reduced = start("--all-orders:60 --outcomes", program)     # it has less to do, but the computer can be busy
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
  known "two stores", ["sxr1", "sxr2"], 2, 2 * interleavings(1, 1), "exit code 0 |   1000\nexit code 0 |   2000"
  known "two stores between other steps", ["nsxr1n", "nsxr2n"], 3, 2 * interleavings(3, 3), ""
  known "a store and a load", ["sxs1", "lxs"], 2, 0, ""
  known "a store and a relaxed load", ["sxr1", "lxr"], 2, 0, ""
  known "two critical sections", ["(q)", "(q)"], 2, 0, "exit code 0 |   0002"
  known "three critical sections", ["(q)", "(q)", "(q)"], 6, 0, "exit code 0 |    0003"
  known "store buffering, sequentially consistent", ["sxs1lys", "sys1lxs"], 5, 0,
    "exit code 0 | 0 1 1100\nexit code 0 | 1 0 1100\nexit code 0 | 1 1 1100"
  known "store buffering, relaxed", ["sxr1lyr", "syr1lxr"], 6, 0,
    "exit code 0 | 0 0 1100\nexit code 0 | 0 1 1100\nexit code 0 | 1 0 1100\nexit code 0 | 1 1 1100"
  known "message passing", ["sxr1sya1", "lyalxr"], 0, 0,
    "exit code 0 |  00 1100\nexit code 0 |  01 1100\nexit code 0 |  11 1100"
  known "message passing, relaxed", ["sxr1syr1", "lyrlxr"], 0, 0,
    "exit code 0 |  00 1100\nexit code 0 |  01 1100\nexit code 0 |  10 1100\nexit code 0 |  11 1100"
  known "lost update", ["lxssxs1", "lxssxs1"], 6, 0, ""
  known "lost update, relaxed", ["lxrsxr1", "lxrsxr1"], 4, 0, ""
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
  for steps in countup(20, 1500, 160):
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
  const List = "lengi: the usual order of the threads"
  check "the switches of an order", $again.text.contains(List), "true"
  check "the same order again", $again.code & split(again.text, List)[0], "101" & found.text.substr(found.text.find('\n') + 1)
  let json = start("--all-orders --format:json", failing)
  check "the order in JSON", $json.text.contains("\"order\":\"" & order & "\""), "true"
  let jsonAgain = start("--format:json --order:" & order, failing)
  check "the same report in JSON", $jsonAgain.code & split(jsonAgain.text, "{\"note\":\"switches\"")[0],
    "101" & json.text.substr(json.text.find('\n') + 1)
  check "--costs", startOf(start("--all-orders --costs", many)),
    "2 --costs cannot be used with --all-orders, use it with --order for one of them"
  check "--costs of one order", startOf(start("--order:first --costs", many)), "0 costs of the heap blocks by line"
  when not defined(macosx):
    check "--inputs", startOf(start("--all-orders --inputs:tests/unit/inputs", many)),
      "2 --all-orders and --order cannot be combined with --inputs or fuzz"
  var isStopped = false
  for seconds in [1, 3, 9]:     # it has to be in the middle of an order, which takes longer on a busy computer
    if isStopped: break
    discard execShellCmd("bin/lengi --color:never --all-orders:20 " & many & " >" & Work & "/out 2>" & Work &
                         "/err </dev/null & sleep " & $seconds & "; kill $!; wait $!")
    isStopped = contents(Work & "/err").contains("lengi: stopped during order ")
  check "SIGTERM", $isStopped, "true"

# --- programs in C

const
  Beside = [("BESIDE_SB", "01, 10, 11"), ("BESIDE_UPDATE", "002, 012, 201, 211, 212"),
            ("BESIDE_MP", "00, 01, 10, 11"), ("BESIDE_RACE", "error"), ("OVERWRITTEN", "21, 90")]
  Assigned = [("ASSIGN", "10 44, 11 44, 20 44, 21 44"), ("ASSIGN_RACE", "99, error")]
  Failures = [("WEAK_FAILURE", "001, 010, 011, 100, 101"), ("FAILURE W=SC R=RLX", "00, 01, 10, 11"),
              ("FAILURE W=RLX R=SC", "01, 10, 11"), ("FAILURE W=SC R=SC", "01, 10, 11")]
  Widths = [("TWO_WIDTHS", "00, 01, 11"), ("WIDE_BUFFERING", "01, 10, 11"),
            ("HALF W=REL R=ACQ", "19, 99"), ("HALF W=REL R=ACQ PART=0", "19, 99"),
            ("HALF WIDE_LOAD W=REL R=ACQ", "19, 99"),
            ("HALF THROUGH W=REL R=ACQ", "19, 99"), ("HALF REST W=REL R=ACQ", "19, 99"),
            ("HALF W=RLX R=ACQ", "99, error"), ("HALF WIDE_LOAD W=REL R=RLX", "99, error"),
            ("HALF APART W=REL R=ACQ", "error")]
  Locks = [("SYNC_RELEASE", "00, 01, 10, 11"), ("SYNC_TAKE", "00, 01, 10, 11"), ("SYNC_LOCK", "12, 21")]
  Others = [("FIRST_VALUE", "39, 99"), ("FIRST_VALUE TOO_EARLY", "error")]
  Fences = [("X86_FENCES", "00, 01, 11"), ("X86_FENCES BUFFERS", "00, 01, 10, 11"), ("X86_FENCES FULL", "01, 10, 11")]
  Classics = [
    ("BUFFERING W=RLX", "00, 01, 10, 11"), ("BUFFERING W=REL R=ACQ", "00, 01, 10, 11"), ("BUFFERING W=SC", "01, 10, 11"),
    ("MESSAGE W=RLX", "00, 01, 10, 11"), ("MESSAGE W=REL R=ACQ", "00, 01, 11"), ("MESSAGE W=RLX R=ACQ", "00, 01, 10, 11"),
    ("MESSAGE W=REL R=RLX", "00, 01, 10, 11"), ("LOAD_FIRST W=RLX", "00, 01, 10"),
    ("TWO_STORES W=RLX", "11, 12, 21, 22"), ("TWO_STORES W=SC", "12, 21, 22"),
    ("LOAD_TWICE", "00, 01, 02, 11, 12, 22"), ("OWN_STORE", "10, 11, 20, 21"),
    ("LOADED", "01, 10, 11"), ("LOADED MORE=40", "01, 10, 11"),
    ("FENCED_BUFFERING W=AR", "00, 01, 10, 11"), ("FENCED_BUFFERING W=SC R=AR", "00, 01, 10, 11"),
    ("FENCED_BUFFERING W=SC", "01, 10, 11"), ("FENCED_DATA W=REL R=ACQ", "09, 11"),
    ("FENCED_DATA W=RLX R=ACQ", "09, error"), ("FENCED_DATA W=REL R=RLX", "09, error"),
    ("UPDATE_BETWEEN", "09, 19, 21"), ("STORE_BETWEEN", "09, 19, error"),
    ("FAILED_ACQUIRES W=REL R=ACQ", "09, 11"), ("FAILED_ACQUIRES W=ACQ R=RLX", "09, error"), ("ONCE", "66"),
    ("MUTEX", "12, 21"), ("READERS", "error")]

proc inC(list: openArray[(string, string)]) =
  ## The options for programs/c/model.c and all results that C allows. `error` is a report of lengi.
  for (options, want) in list:
    var command = "--all-orders:60 --outcomes"
    for o in split(options, ' '): command.add " --c-option:-D" & o
    let r = start(command, "tests/unit/programs/c/model.c")
    var got: seq[string] = @[]
    for text in outcomes(r): got.add split(text, " | ")[^1]
    sort got
    check "results of model.c with " & options, join(got, ", "), want
    check "end of model.c with " & options, $(count(r) notin ["", "not all"]), "true"

proc many() =
  ## With too many operations some results are missing, and the output says so.
  inC [("MANY=3", "00, 01, 10, 11"), ("MANY=3 FENCED", "00, 01, 10, 11"), ("MANY=40 BUFFERS", "01, 10, 11")]
  const NotCovered = "not covered: values older than 32 sequentially consistent operations or fences"
  for (options, isCut) in [("MANY=3", false), ("MANY=3 FENCED", false), ("MANY=40", true), ("MANY=40 FENCED", true)]:
    var command = "--all-orders:60"
    for o in split(options, ' '): command.add " --c-option:-D" & o
    let r = start(command, "tests/unit/programs/c/model.c")
    check "what " & options & " does not cover", $r.text.contains(NotCovered), $isCut

proc wrongOrders() =
  const Model = "tests/unit/programs/c/model.c"
  let store = start("--c-option:-DWRONG_ORDER", Model)
  check "a store that acquires", $store.code & " " & store.lines[0],
    "101 error: bad-call: an atomic store with a memory order that acquires"
  let load = start("--c-option:-DWRONG_ORDER --c-option:-DLOADS", Model)
  check "a load that releases", $load.code & " " & load.lines[0],
    "101 error: bad-call: an atomic load with a memory order that releases"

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
  if n >= 30: check "enough programs compared", $(3 * compared >= 2 * n), "true"

proc argument(i, default: int): int =
  result = default
  if paramCount() >= i:
    try: result = parseInt(paramStr(i))
    except: discard

prepare "torders"
known()
bounded()
handOver()
limits()
inC Classics
inC Beside
inC Assigned
inC Failures
inC Widths
inC Locks
inC Others
many()
wrongOrders()
when not defined(macosx): inC Fences      # these functions are for x86-64
randomPrograms(argument(2, 1), argument(1, 30))
finish()
