## Tests of `--contracts`. Run it in the root folder of the project, after `build.sh`.

import std / [syncio, os, envvars, strutils]

const
  Out = "nimcache/tcontracts.out"
  Folder = "tests/unit/contracts/"

{.feature: "assumeSync".}

let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
var errors = 0

proc fail(what, got: string) =
  inc errors
  stderr.write "tcontracts: " & what & ": got\n" & got & "\n"

proc start(args: string; code: var int): string =
  ## The messages of lengi.
  code = execShellCmd("bin/lengi --nimony:" & nimony & " " & args & " >/dev/null 2>" & Out)
  result = try: readFile(Out) except: "no output"

proc check(argument: string; expected: seq[string]) =
  ## The parts must be in the report, in this order.
  var code = 0
  let got = start("--contracts " & Folder & "broken.nim " & argument, code)
  if code != 101: fail argument & ": exit code " & $code, got
  var rest = got
  for part in expected:
    let i = rest.find(part)
    if i < 0:
      fail argument & ": no " & part, got
      return
    rest = rest.substr(i + part.len)

proc message(args, expected: string; wanted: int) =
  var code = 0
  let got = start(args, code)
  if code != wanted or not got.contains(expected) or (expected.len == 0 and got.len > 0): fail args & ": exit code " & $code, got

proc atLeast(args, before: string; least: int) =
  ## The number behind `before` in the messages. The program has `least` procs with contracts, and the standard library
  ## of a newer compiler has more of them.
  var code = 0
  let got = start(args, code)
  let i = got.find(before)
  var n = 0
  if i >= 0:
    var k = i + before.len
    while k < got.len and got[k] in {'0'..'9'}:
      n = n * 10 + (ord(got[k]) - ord('0'))
      inc k
  if code != 0 or n < least: fail args & ": exit code " & $code, got

check "ensures", @["half breaks its ensures: result * 2 == x", "broken.nim(14, 26) in half", "broken.nim(58, 25) in run",
                   "result is 3", "x is 7", "result * 2 is 6"]
check "requires", @["the call of second breaks its requires: s.len > 1", "at tests/unit/contracts/broken.nim(59, 23) in run",
                    "s is @[1]", "s.len is 1", "the clause is at tests/unit/contracts/lists.nim(4, 34)"]
check "old", @["push breaks its ensures", "in push", "top: 1)", "x is 3", "old(s.items.len) is 1", "s.items.len is 2"]
check "assume", @["this assume is false: n < 10", "broken.nim(23, 5) in next", "n is 30"]
check "invariant", @["this invariant is false: result >= 0", "broken.nim(29, 7) in total", "result is -3"]
check "assert", @["this assert is false: n < 6", "n is 6"]
check "generic", @["largest breaks its ensures", "lists.nim(6, 73) in largest", "broken.nim(66, 22) in run", "result is \"b\""]
check "yield", @["downTo breaks its ensures: result >= last", "lists.nim(11, 43) in run", "result is -1"]
check "loop", @["the call of down breaks its requires: n > 0", "broken.nim(39, 12) in walk", "n is 0"]
check "method", @["area breaks its ensures", "broken.nim(42, 31) in area", "result is -4"]
check "raises", @["checked breaks its ensures: result == x", "result is 50", "x is 51"]
check "value", @["the call of checked breaks its requires: x > 0", "broken.nim(79, 10) in run", "x is -5"]
check "c", @["the call of cAbs breaks its requires: x > -10", "x is -20"]
check "nested", @["inner breaks its ensures: sum > by", "in inner", "in outer", "sum is 4"]
check "library", @["the call of [] breaks its requires: i < s.len and i >= 0", "broken.nim(84, 10) in run", "i is 7",
                   "the clause is at std/system/seqimpl.nim("]
check "countup", @["countup breaks its ensures: a <= result and result <= b", "broken.nim(86, 21) in run", "result is -56"]

message "--contracts " & Folder & "broken.nim none", "lengi: tested the contracts of 0 procs", 0
message "--contracts " & Folder & "skipped.nim",
  "lengi: not tested, it calls a proc with a var parameter: grow(x) at tests/unit/contracts/skipped.nim(18, 28)", 0
message "--contracts --format:json " & Folder & "skipped.nim", "{\"note\":\"contracts\",\"procs\":2,\"skipped\":[{\"file\":", 0
message "--contracts --format:json " & Folder & "broken.nim ensures",
  "\"values\":[\"result is 3\",\"x is 7\",\"result * 2 is 6\"]", 101
atLeast "--contracts tests/good/contracts.nim", "lengi: tested the contracts of ", 51
message "--contracts " & Folder & "names.nim", "the call of upTo breaks its requires: n > 1", 101
message "--contracts --laws " & Folder & "broken.nim", "--contracts cannot be used with", 2
message "--contracts tests/unit/programs/lines.c", "are for programs in Nimony", 2
message Folder & "broken.nim ensures", "", 0      # another cache, without the tests

message "--weak-contracts " & Folder & "weak.nim", """
lengi: no `ensures` and no later error noticed these wrong results:
  largest at tests/unit/contracts/weak.nim(7, 55): one less, s[0]
  sortPair at tests/unit/contracts/weak.nim(12, 34): s unchanged
  isSmall at tests/unit/contracts/weak.nim(26, 30): true
  name at tests/unit/contracts/weak.nim(24, 52): "", text
lengi: tried 15 wrong results: 6 noticed by `ensures`, 3 by a later error, 6 not noticed, 0 without a difference
""", 0
message "--weak-contracts --runs:2 " & Folder & "weak.nim x", "13 more were not tried, see --runs and --time", 4
var searchCode = 0
let search = start("--weak-contracts " & Folder & "starts_itself.nim", searchCode)
if searchCode != 0 or search.count("lengi: tried ") != 1: fail "a search in a program that starts itself", search
message "--weak-contracts --format:json " & Folder & "weak.nim",
  "\"proc\":\"sortPair\",\"result\":\"s unchanged\",\"file\":\"tests/unit/contracts/weak.nim\",\"line\":12}", 0
message "--weak-contracts " & Folder & "broken.nim ensures",
  "lengi: the run without a wrong result ends with a report, no wrong result was tried", 101
message "--weak-contracts --many-seeds:2 " & Folder & "weak.nim", "--weak-contracts cannot be used with", 2

message "--contracts " & Folder & "more.nim", "lengi: tested the contracts of 5 procs", 0
message "--contracts " & Folder & "more.nim thirds",
  "requires: x div 3 > 1 and x mod 3 == 0\n  at tests/unit/contracts/more.nim(25, 29) in main\n", 101
message "--contracts " & Folder & "more.nim thirds", "\n  x is 7\n  x div 3 is 2\n  x mod 3 is 1\n", 101
message "--contracts " & Folder & "more.nim text",
  "\n  s is \"tenob\"\n  find(s, 'b', 0, -1) is 4\n  find(s, \"no\", 0, -1) is 2\n", 101
message "--contracts " & Folder & "more.nim parts", "\n  n is 1\n  s is \"400\"\n", 101
message "--weak-contracts " & Folder & "more.nim", """
  count at tests/unit/contracts/more.nim(6, 28): 0, one less
  share at tests/unit/contracts/more.nim(8, 29): 0
  letter at tests/unit/contracts/more.nim(10, 29): '\0'
lengi: tried 4 wrong results: 0 noticed""", 0

message "--contracts " & Folder & "clauses.nim",
  "lengi: not tested, it calls a proc with a var parameter: grow(n) at tests/unit/contracts/clauses.nim(22, ", 0
message "--contracts " & Folder & "clauses.nim assume", "this assume is false: x < 10\n  at tests/unit/contracts/clauses.nim(19, ", 101
# The clause of `root` calls `isPositive` with a number that breaks its own `requires`.
message "--contracts " & Folder & "clauses.nim clause", "the call of isPositive breaks its requires: x > -100\n", 101
message "--contracts " & Folder & "clauses.nim clause", "\n  x is -200\n", 101
message "--contracts tests/leng/unreachable", "--contracts needs the source of the program and not a folder", 2

echo "tcontracts: ", errors, " errors"
if errors > 0: quit 1
