## Tests of `lengi test`, `--track`, `--costs`, `--fail-allocs` and the places in reports. Run it in the root folder
## of the project, after `build.sh`.

import std / [syncio, os, envvars, strutils]
import "../../src/cheaders"

const
  Out = "nimcache/tcommand.out"
  Err = "nimcache/tcommand.err"

{.feature: "assumeSync".}

var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tcommand: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc check(what: string; got, expected: bool) = check what, $got, $expected

proc lengi(args: string): string =
  ## The exit code and stdout.
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  let code = execShellCmd("bin/lengi test --nimony:" & nimony & " " & args & " >" & Out & " 2>" & Err)
  result = $code & "\n"
  try: result.add readFile(Out)
  except: discard

const Folder = "tests/unit/programs"

proc withoutLibraryLines(line: string): string =
  ## `inlined from std/assertions.nim(34, 7)` ends with the name of the file: another version of the library has other lines.
  let at = line.find(" std/")
  let open = if at < 0: -1 else: line.find('(', at)
  result = if open < 0: line else: line.substr(0, open - 1)

proc linesOf(program, options: string; starts: openArray[string]; wanted = -1): string =
  ## The lines on stderr that begin like one of `starts`. A test that expects no line has to name the exit code, or it would
  ## pass when lengi does not run at all.
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  let code = execShellCmd("bin/lengi --nimony:" & nimony & " " & options & " " & program & " >" & Out & " 2>" & Err)
  result = if wanted >= 0 and code != wanted: "exit code " & $code & "\n" else: ""
  try:
    for line in splitLines(readFile(Err)):
      for start in starts:
        if line.startsWith(start): result.add line & "\n"
  except: discard
  if result.len == 0 and wanted < 0: result = "no such line, exit code " & $code & "\n"

proc costs(options: string): string =
  ## What `costs.nim` pays for the lines 10, 15 and 17, only line 10 in JSON.
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  discard execShellCmd("bin/lengi --nimony:" & nimony & " " & options & " " & Folder & "/costs.nim >" & Out & " 2>" & Err)
  result = ""
  try:
    for line in splitLines(readFile(Err)):
      let i = line.find("\"line\":10,")
      if i >= 0: result.add line.substr(i, line.find('}', i) - 1) & "\n"
      elif line.find("costs.nim(10)") > 0 or line.find("costs.nim(15)") > 0 or line.find("costs.nim(17)") > 0:
        result.add line & "\n"
  except: discard

proc counts(options: string): string =
  ## What `--costs` prints for `counts.nim` after the table of the heap blocks, or the member `counts` in JSON.
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  discard execShellCmd("bin/lengi --nimony:" & nimony & " " & options & " " & Folder & "/counts.nim >" & Out & " 2>" & Err)
  result = ""
  try:
    let text = readFile(Err)
    let table = text.find("lengi: reference count changes")
    let member = text.find("\"counts\":")
    if table >= 0: result = text.substr(table)
    elif member >= 0: result = text.substr(member)
  except: discard

proc history(options: string): string =
  linesOf(Folder & "/history.nim", options, ["lengi: block ", "  see its history"])

proc events(options: string): string =
  ## What `--track` shows before the report.
  discard history(options)
  result = ""
  try: result = readFile(Err)
  except: discard
  let report = result.find("lengi: error: ")
  if report >= 0: result.setLen report

check "errors", lengi(Folder), """101
tests/unit/programs/tfreed.nim: error
tests/unit/programs/tgood.nim: ok
tests/unit/programs/tleak.nim: ok
tests/unit/programs/tquit.nim: exit code 3
half
4 programs: 2 ok, 2 failed, 0 unsupported
"""
check "closed descriptors", linesOf(Folder & "/closes.nim", "--many-seeds:2", ["lengi: "]), """lengi: seed 0 fails
lengi: error: null-access: 8-byte write at address 8, probably a field or element of nil
"""
check "the file of the program", (try: readFile("nimcache/closes.out") except: "none"), "hello"

check "options", lengi(Folder & " --leaks --many-seeds:2"), """101
tests/unit/programs/tfreed.nim: error
tests/unit/programs/tgood.nim: ok
tests/unit/programs/tleak.nim: leak
tests/unit/programs/tquit.nim: exit code 3
half
4 programs: 1 ok, 3 failed, 0 unsupported
"""
check "exit codes of the program", lengi("tests/unit/endings"), """101
tests/unit/endings/tquit101.nim: exit code 101
tests/unit/endings/tquit102.nim: exit code 102
tests/unit/endings/tquit103.nim: exit code 103
tests/unit/endings/tunsupported.nim: unsupported
4 programs: 0 ok, 3 failed, 1 unsupported
"""
check "known reports", lengi("tests/unit/known"), """0
tests/unit/known/tfreed.nim: known use-after-free
tests/unit/known/tleak.nim: ok
2 programs: 1 ok, 1 known, 0 failed, 0 unsupported
"""
check "known reports in colour", lengi("tests/unit/known --leaks --color:always"), """0
tests/unit/known/tfreed.nim: known use-after-free
tests/unit/known/tleak.nim: known leak
2 programs: 0 ok, 2 known, 0 failed, 0 unsupported
"""
check "known reports of a program that moves the cursor", lengi("tests/unit/known/cursor"), """0
tests/unit/known/cursor/tcursor.nim: known use-after-free
1 program: 0 ok, 1 known, 0 failed, 0 unsupported
"""
check "known leak", lengi("tests/unit/known --leaks"), """0
tests/unit/known/tfreed.nim: known use-after-free
tests/unit/known/tleak.nim: known leak
2 programs: 0 ok, 2 known, 0 failed, 0 unsupported
"""
check "known reports of options that are not given", lengi("tests/unit/known/options"), """0
tests/unit/known/options/tchanged.nim: ok
tests/unit/known/options/tlost.nim: ok
tests/unit/known/options/tsteps.nim: ok
3 programs: 3 ok, 0 failed, 0 unsupported
"""
check "known changed-param", lengi("tests/unit/known/options --exclusive").contains("tchanged.nim: known changed-param\n"), true
check "known lost-update", lengi("tests/unit/known/options --lost-updates").contains("tlost.nim: known lost-update\n"), true
check "known step-limit", lengi("tests/unit/known/options --max-steps:100000").contains("tsteps.nim: known step-limit\n"), true
check "known reports that do not come", lengi("tests/unit/known/fixed"), """101
tests/unit/known/fixed/tfixed.nim: no out-of-bounds report, correct the line `# lengi: known`
tests/unit/known/fixed/tother.nim: no out-of-bounds report, correct the line `# lengi: known`
2 programs: 0 ok, 2 failed, 0 unsupported
"""
const Unchecked = "lengi: noAlloc was not checked for never, tiny: they did not run as a proc of their own. The " &
  "compiler puts a small proc into its callers, {.noinline.} prevents that\n"
check "procs with noAlloc that did not run", linesOf(Folder & "/unchecked.nim", "", ["lengi: "]), Unchecked
check "procs with noAlloc that did not run, as JSON", linesOf(Folder & "/unchecked.nim", "--format:json", ["{"]),
  "{\"note\":\"no-alloc-unchecked\",\"procs\":[\"never\",\"tiny\"]}\n"
check "number of the block", history(""), "  see its history with --track:4\n"
check "history", events("--track:4"), """
lengi: block 4 allocated at tests/unit/programs/history.nim(10, 15) in main
  called from tests/unit/programs/history.nim(15, 1) in the top level of history.nim
lengi: block 4 references 1 -> 2 at tests/unit/programs/history.nim(11, 11) in main
  called from tests/unit/programs/history.nim(15, 1) in the top level of history.nim
lengi: block 4 references 2 -> 1 at tests/unit/programs/history.nim(3, 11)
  called from tests/unit/programs/history.nim(7, 3)
  called from tests/unit/programs/history.nim(12, 3) in main
  called from tests/unit/programs/history.nim(15, 1) in the top level of history.nim
lengi: block 4 freed at tests/unit/programs/history.nim(3, 11) in main
  called from tests/unit/programs/history.nim(15, 1) in the top level of history.nim
"""
check "no hint at the history in the history", $history("--track:4").contains("see its history"), "false"
# how many blocks `echo` allocates depends on the version of the standard library
check "no such block", history("--track:1000").startsWith(
  "  see its history with --track:4\nlengi: block 1000 was not allocated, the program allocated "), true
check "costs", costs("--costs"), """
         1          800            0        1          0      0  tests/unit/programs/costs.nim(15)  var unused {.used.} = newSeq[int](100)
         3           88           88        2          2      0  tests/unit/programs/costs.nim(17)  var more = items
         2           24           24        0          2      0  tests/unit/programs/costs.nim(10)  let it = items[i]
"""
proc withoutLine(lines, place: string): string =
  result = ""
  for line in splitLines(lines):
    if line.len > 0 and not line.contains(place): result.add line & "\n"

# The first line of `main` also gets what `echo` copies into its buffer, which depends on the standard library.
check "copies that were not needed", withoutLine(linesOf(Folder & "/copies.nim", "--costs",
    ["         1           24", "         1           32", "         2           40", "         3           48", "lengi: the"]),
    "copies.nim(33)"), """
         3           48           48        1          2      0  tests/unit/programs/copies.nim(30)  let t = s             # needless, with the blocks of both items
         2           40           40        1          1      0  tests/unit/programs/copies.nim(27)  let t = s             # needless, with the block of the item
         1           32           32        0          1      0  tests/unit/programs/copies.nim(24)  let t = s             # needless
         1           32           24        0          0      0  tests/unit/programs/copies.nim(21)  t.add 1
         1           24           24        0          1      0  tests/unit/programs/copies.nim(9)  let t = s             # needless
         1           24           24        0          0      0  tests/unit/programs/copies.nim(12)  let t = s             # needed, the original changes
         1           24           24        0          0      0  tests/unit/programs/copies.nim(16)  var t = s             # needed, the copy changes
         1           24           24        0          0      0  tests/unit/programs/copies.nim(20)  var t = s             # needed, the copy grows
lengi: the original of 2 copied blocks is not known, the column `needless` leaves them out
"""
check "who keeps a block", linesOf(Folder & "/kept.nim", "--track:4", ["lengi: block 4 was", "  global", "  block"]), """
lengi: block 4 was not freed, it is kept by
  global cache of 16 bytes, at offset 8
  block 6+16, allocated at tests/unit/programs/kept.nim(16, 20)
  block 5+16, allocated at tests/unit/programs/kept.nim(16, 20)
"""
check "a block that is lost", linesOf(Folder & "/lib/std/lost.nim", "--track:1", ["lengi: block 1 was"]),
  "lengi: block 1 was not freed, the program cannot reach it any more\n"
check "the line that keeps most", linesOf(Folder & "/kept.nim", "--costs", ["lengi: see"]),
  "lengi: see who keeps the last block of tests/unit/programs/kept.nim(16) with --track:6\n"
check "costs as JSON", costs("--costs --format:json"), "\"line\":10,\"blocks\":2,\"bytes\":24,\"copied\":24,\"unread\":0,\"needless\":2,\"unknown\":0,\"kept\":0,\"lastKept\":0\n"
# In `counts.nim` the caller of `keep` releases its `n`, and the loop releases `k`: these two cancel. A reference that is
# stored, one that is returned, and `GC_ref` with `GC_unref` do not.
check "reference count changes", counts("--costs"), """
lengi: reference count changes by line
       inc       dec    cancel  line
         3         0         3  tests/unit/programs/counts.nim(10)  t.kids.add n
         3         0         3  tests/unit/programs/counts.nim(25)  let k = t.kids[i]
         0         7         0  tests/unit/programs/counts.nim(19)  var t = Tree(kids: @[])
         0         3         0  tests/unit/programs/counts.nim(20)  for i in 0 ..< 3:
         0         3         0  tests/unit/programs/counts.nim(24)  for i in 0 ..< t.kids.len:
         3         0         0  tests/unit/programs/counts.nim(29)  other.kids.add t.kids[i]
         0         1         0  tests/unit/programs/counts.nim(6)  Tree = object
         1         0         0  tests/unit/programs/counts.nim(12)  proc pick(t: Tree; i: int): Node {.noinline.} = t.kids[i]
         1         0         0  tests/unit/programs/counts.nim(15)  GC_ref n
        11        14         6  all
lengi: 6 of 11 increments cancelled, 54 %
lengi: cancelled increments of a parameter: 3 of `n` in keep
lengi: reference count changes by proc
       inc       dec    cancel  proc
         6        13         3  main at tests/unit/programs/counts.nim(18)
         3         0         3  keep at tests/unit/programs/counts.nim(9)
         1         0         0  pick at tests/unit/programs/counts.nim(12)
         1         0         0  pin at tests/unit/programs/counts.nim(14)
         0         1         0  GC_unref at tests/unit/programs/counts.nim(16)
"""
check "reference count changes as JSON", $counts("--costs --format:json").startsWith(
  "\"counts\":{\"inc\":11,\"dec\":14,\"cancel\":6,\"lines\":[{\"file\":\"tests/unit/programs/counts.nim\",\"line\":10,\"inc\":3,\"dec\":0,\"cancel\":3},"), "true"
check "the parameters as JSON", $counts("--costs --format:json").endsWith(
  "\"params\":[{\"param\":\"n\",\"proc\":\"keep\",\"cancel\":3}]}}\n"), "true"
for number in ["4", "5"]:
  check "a partly initialised copy, history of block " & number,
    linesOf(Folder & "/partly.nim", "--track:" & number, ["lengi: error", "lengi: block " & number & " freed"]),
    "lengi: block " & number & " freed at tests/unit/programs/partly.nim(" & (if number == "4": "10" else: "11") &
      ", 3) in main\n"
check "one report for a list", linesOf("tests/bad/leak_list.nim", "--leaks", ["lengi: "]), """
lengi: error: leak: heap block of 16 bytes is not reachable and was not freed, with 99 more lost blocks behind it, 1584 bytes in total
"""
check "independent leaks", linesOf("tests/bad/leak_two.nim", "--leaks", ["lengi: "]), """
lengi: error: leak: heap block of 8 bytes is not reachable and was not freed
lengi: error: leak: heap block of 16 bytes is not reachable and was not freed
"""
check "shared block and cycle behind a block", linesOf("tests/bad/leak_groups.nim", "--leaks", ["lengi: ", "  block ", "  ... "]), """
lengi: error: leak: heap block of 16 bytes is not reachable and was not freed, with 1 more lost block behind it, 24 bytes in total
lengi: error: leak: heap block of 32 bytes is not reachable and was not freed
lengi: error: leak: heap block of 40 bytes is not reachable and was not freed
lengi: error: leak: 3 heap blocks, 168 bytes in total, refer to each other and are not reachable, with 1 more lost block behind them, 72 bytes in total
  block 8 refers to block 9
  block 9 refers to block 8
  ... and 1 more block
"""
check "no hint for the tracked block", linesOf("tests/bad/leak_two.nim", "--leaks --track:4", ["  see its history"]),
  "  see its history with --track:5\n"
check "GC_ref without GC_unref", linesOf("tests/bad/leak_gc_ref.nim", "--leaks", ["lengi: ", "  help"]), """
lengi: error: leak: heap block of 16 bytes is not reachable and was not freed
  help: the object counts 1 reference, but it does not exist any more. A ref was overwritten or freed without =destroy, for example by zeroMem, copyMem or dealloc, or `GC_unref` was not called after `GC_ref`.
"""
check "calls of GC_ref", linesOf("tests/bad/leak_gc_ref.nim", "--track:4", ["lengi: block 4 counts", "lengi: 1", "  GC_"]), """
lengi: block 4 counts 1 reference, but it does not exist any more
lengi: 1 call of GC_ref and 0 calls of GC_unref for block 4
  GC_ref at tests/bad/leak_gc_ref.nim(10, 3)
"""
check "refs that were overwritten", linesOf("tests/bad/leak_ref_cleared.nim", "--leaks --track:4", ["lengi: block 4 counts", "lengi: 0", "  GC_"]),
  "lengi: block 4 counts 2 references, but none of them exists any more\n"
check "one pointer that counts twice", linesOf(Folder & "/counted_twice.nim", "--leaks --track:4", ["lengi: block 4 counts", "lengi: 1", "  GC_", "  help: the object"], 102),
  ""
check "released by the hook of another object", linesOf(Folder & "/released_behind.nim", "--track:4", ["lengi: block 4 counts", "lengi: 1", "  GC_"]),
  "lengi: block 4 counts 1 reference, but it does not exist any more\n"
check "leaks of the same origin", linesOf("tests/bad/leak_loop.nim", "--leaks", ["lengi: ", "  called from"]), """
lengi: error: leak: heap block of 8 bytes is not reachable and was not freed; 29 more leaks of the same origin, 232 bytes in total
  called from tests/bad/leak_loop.nim(11, 9)
  called from tests/bad/leak_loop.nim(16, 1)
lengi: error: leak: heap block of 8 bytes is not reachable and was not freed
  called from tests/bad/leak_loop.nim(13, 7)
  called from tests/bad/leak_loop.nim(16, 1)
"""
check "leaks before quit", linesOf("tests/bad/leak_quit.nim", "--leaks", ["lengi: "]), """
lengi: error: leak: heap block of 8 bytes is not reachable and was not freed; 2 more leaks of the same origin, 16 bytes in total
"""
check "deadlock after the end of a thread with a lock", linesOf("tests/bad/deadlock_held_lock.nim", "", ["  thread 1"]), """
  thread 1 ended without releasing global guard of 24 bytes, taken at tests/bad/deadlock_held_lock.nim(11, 3)
"""
check "leak of a thread variable", linesOf("tests/bad/leak_thread_var.nim", "--leaks", ["lengi: ", "  help"]), """
lengi: error: leak: heap block of 78 bytes is not reachable and was not freed; 1 more leak of the same origin, 78 bytes in total
  help: the thread variable line had this block when its thread ended, and Nimony does not destroy thread variables. Empty it or set it to nil before the thread ends.
"""
check "cycle", linesOf("tests/bad/leak_cycle_closure.nim", "--leaks", ["lengi: ", "  block ", "  allocated at"]), """
lengi: error: leak: 4 heap blocks, 88 bytes in total, refer to each other and are not reachable
  block 4 refers to block 5
  allocated at tests/bad/leak_cycle_closure.nim(12, 3)
  block 5 refers to block 7
  allocated at tests/bad/leak_cycle_closure.nim(12, 22)
  block 7 refers to block 6
  allocated at tests/bad/leak_cycle_closure.nim(16, 17)
  block 6 refers to block 4
  allocated at tests/bad/leak_cycle_closure.nim(13, 20)
  block 4 holds the variables of work that closures capture
"""
const Captured = ["  block ", "  the closure", "   10 |"]
check "closure in a field of the object it captures", linesOf("tests/bad/leak_closure.nim", "--leaks", Captured), """
  block 4 refers to block 5
  block 5 refers to block 4
  block 4 holds the variables of makeButton that closures capture
  the closure at tests/bad/leak_closure.nim(10, 20) captures b, and b.onClick holds this closure
   10 |   b.onClick = proc () {.closure.} =
"""
check "closure behind two fields and a seq", linesOf("tests/bad/leak_cycle_closure.nim", "--leaks", ["  the closure"]),
  "  the closure at tests/bad/leak_cycle_closure.nim(13, 35) captures router, and router.routes[0].handler holds " &
  "this closure\n"
check "closure in a seq", linesOf("tests/bad/leak_closure_seq.nim", "--leaks", ["  the closure"]),
  "  the closure at tests/bad/leak_closure_seq.nim(11, 23) captures e, and e.handlers[0] holds this closure\n"
check "closure made by a closure", linesOf("tests/bad/leak_closure_deep.nim", "--leaks", ["  the closure", "  block 4 holds"]),
  "  block 4 holds the variables of makeButton that closures capture\n" &
  "  the closure at tests/bad/leak_closure_deep.nim(13, 22) captures b, and b.onClick holds this closure\n"
check "closure that does not use the variable", linesOf("tests/bad/leak_closure_shared.nim", "--leaks", ["  its variable"]),
  "  its variable form refers to block 5, and form.onOpen holds the closure at " &
  "tests/bad/leak_closure_shared.nim(12, 22), which keeps block 4 alive\n"
check "closure captured by a closure", linesOf("tests/bad/leak_closure_inner.nim", "--leaks", ["  its variable", "  help"]), """
  its variable inner holds the closure at tests/bad/leak_closure_inner.nim(7, 20), which uses these variables too
  help: a closure that another closure of the same proc captures is stored with the variables it uses itself, and reference counting never frees such a block. Declare the captured one as a nested proc and call it by its name, or make the variable nilable and set it to nil after the last call.
"""
check "no closure in another cycle", linesOf("tests/bad/leak_cycle.nim", "--leaks", ["  block ", "  help"]), """
  block 4 refers to block 5
  block 5 refers to block 4
  help: reference counting never frees refs that refer to each other. Set one of these fields to nil when the objects are no longer needed, or declare it {.cursor.} if another ref keeps its target alive for as long as the field is used. If the blocks are from alloc, free each of them with dealloc.
"""
check "closure as JSON", $linesOf("tests/bad/leak_closure.nim", "--leaks --format:json", ["{\"kind\":\"leak\""]).contains(
  ",\"closure\":{\"block\":4,\"owner\":\"makeButton\",\"variable\":\"b\",\"target\":5,\"holderBlock\":5,\"holder\":" &
  "\"b.onClick\",\"proc\":\"an anonymous proc\",\"captures\":true,\"file\":\"tests/bad/leak_closure.nim\",\"line\":10," &
  "\"col\":20},\"help\":"), "true"
let otherCycle = linesOf("tests/bad/leak_cycle.nim", "--leaks --format:json", ["{\"kind\":\"leak\""])
check "no closure in the JSON of another cycle", otherCycle.len > 0 and not otherCycle.contains("\"closure\""), true
check "cycle as JSON", $linesOf("tests/bad/leak_cycle.nim", "--leaks --format:json", ["{\"kind\":\"leak\""]).contains(
  "\"steps\":[{\"text\":\"block 4 refers to block 5\",\"file\":\"tests/bad/leak_cycle.nim\",\"line\":9,\"col\":15,\"callers\":[" &
  "{\"file\":\"tests/bad/leak_cycle.nim\",\"line\":14,\"col\":1}],\"fromBlock\":4,\"toBlock\":5}"), "true"
check "cycle of blocks from a wrapper", linesOf("tests/bad/leak_cycle_wrapper.nim", "--leaks", ["  block ", "  allocated at", "  called from"]), """
  block 4 refers to block 5
  allocated at tests/bad/leak_cycle_wrapper.nim(9, 16)
  called from tests/bad/leak_cycle_wrapper.nim(12, 7)
  called from tests/bad/leak_cycle_wrapper.nim(18, 1)
  block 5 refers to block 4
  allocated at tests/bad/leak_cycle_wrapper.nim(9, 16)
  called from tests/bad/leak_cycle_wrapper.nim(13, 7)
  called from tests/bad/leak_cycle_wrapper.nim(18, 1)
"""
check "places in a generic of the library", linesOf("tests/bad/generic_add_twice.nim", "", ["  allocated at", "  freed at"]), """
  allocated at tests/bad/generic_add_twice.nim(11, 8)
  freed at tests/bad/generic_add_twice.nim(13, 8)
"""
check "callers of a wrapper", linesOf("tests/bad/uaf_wrapper.nim", "", ["  allocated at", "  freed at", "  called from"]), """
  called from tests/bad/uaf_wrapper.nim(24, 1) in the top level of uaf_wrapper.nim
  allocated at tests/bad/uaf_wrapper.nim(8, 27)
  called from tests/bad/uaf_wrapper.nim(18, 7)
  freed at tests/bad/uaf_wrapper.nim(11, 29)
  called from tests/bad/uaf_wrapper.nim(14, 23)
  called from tests/bad/uaf_wrapper.nim(20, 3)
"""
check "calls on one line", linesOf("tests/unit/programs/tfreed.nim", "", ["  allocated at", "  freed at", "  called from"]), """
  called from tests/unit/programs/tfreed.nim(9, 1) in the top level of tfreed.nim
  allocated at tests/unit/programs/tfreed.nim(4, 16)
  freed at tests/unit/programs/tfreed.nim(6, 3)
"""
proc message(command: string): string =
  ## The exit code and the last line of stderr.
  let code = execShellCmd(command & " >" & Out & " 2>" & Err)
  result = $code & " "
  try: result.add strip(readFile(Err)).split('\n')[^1]
  except: discard

proc lostReport(): string =
  ## A program whose error depends on a random byte: the report must be there whenever a seed fails.
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  result = ""
  for i in 0 .. 7:
    let code = execShellCmd("bin/lengi --many-seeds:4 --nimony:" & nimony & " " & Folder & "/chance.nim >" & Out & " 2>" & Err)
    var text = ""
    try: text = readFile(Err)
    except: discard
    if code != 0 and code != 101 or (code == 0) == text.contains("use-after-free"): result.add $code & "\n" & text

check "report of the run that failed", lostReport(), ""
check "input that does not end", message("(sleep 3 | bin/lengi --many-seeds:1 tests/leng/unreachable 2>&1 1>/dev/null | head -1 >&2)"),
  "0 lengi: waiting for the end of the input on stdin, use < /dev/null if there is none"
proc seeds(target: string): string =
  message("bin/lengi --many-seeds:2 --nimony:" & quoteShell(getEnv("NIMONY", "compiler/bin/nimony")) & " " & target)

check "seeds, exit code of the program", seeds("tests/unit/endings/tquit103.nim"), "103 lengi: seed 0 ends with exit code 103"
check "seeds, number of the first file", seeds(Folder & "/c/first_file.c"), "0 lengi: 2 seeds without an error"
check "result file closed by the program", seeds("tests/unit/programs/closes_all.nim"),
  "0 lengi: 2 seeds without an error"
check "result file closed before an error",
  linesOf("tests/unit/programs/closes_all.nim x", "--many-seeds:2", ["lengi: "]), """lengi: seed 0 fails
lengi: error: use-after-free: 8-byte read of released heap block of 8 bytes
"""
check "no folder", message("bin/lengi test tests/unit/nothing"), "2 lengi: cannot read the folder tests/unit/nothing"
check "no programs", message("bin/lengi test tests/leng"), "2 lengi: no programs t*.nim in tests/leng"
check "heap limit", message("bin/lengi -d:nimMaxHeap=x --help"),
  "2 lengi: cannot use the option -d:nimMaxHeap=x, see lengi --help"
check "path like the heap limit", message("bin/lengi --path:nimMaxHeap=x --help"), "0 "
check "no more files", message("(ulimit -n 4; bin/lengi test tests/unit/endings)"),
  "2 lengi: cannot keep the output of a run"
check "no more processes", message("bash -c 'ulimit -u 1; exec bin/lengi --many-seeds:1 tests/leng/unreachable' < /dev/null"),
  "2 lengi: cannot start a process for a run"
when defined(linux):   # `env` of macOS cannot ignore signals, and there is no /dev/full
  check "not enough memory", message("(ulimit -v 5200000; bin/lengi tests/unit/programs/many_blocks.nim)"),
    "2 lengi: out of memory"
  check "process that cannot be waited for",
    message("env --ignore-signal=CHLD bin/lengi --many-seeds:1 tests/leng/unreachable < /dev/null"),
    "2 lengi: cannot wait for the process of a run"
  proc full(): string =
    ## The output of the run does not fit where it goes.
    discard execShellCmd("bin/lengi test --nimony:" & quoteShell(getEnv("NIMONY", "compiler/bin/nimony")) &
                         " tests/unit/programs > /dev/full 2>" & Err)
    result = ""
    try: result = $readFile(Err).contains("lengi: the output of the run could not be shown completely")
    except: discard
  check "output that does not fit", full(), "true"
check "no compiler", message("bin/lengi --nimony:nothing/nimony " & Folder & "/history.nim"),
  "2 lengi: cannot run the compiler nothing/nimony, name it with --nimony:/path/to/nimony/bin/nimony"
check "no compiler of Nim 2", message("bin/lengi nim --nim:nothing/nim " & Folder & "/nim2/bounds.nim"),
  "2 lengi: cannot run the compiler nothing/nim, name it with --nim:/path/to/nim/bin/nim"
check "laws of a folder", message("bin/lengi --laws tests/leng/unreachable"),
  "2 lengi: --laws needs the files *.s.nif of the compiler two folders above tests/leng/unreachable"
proc lockedFolder(options, program: string): bool =
  ## If lengi says why it cannot work in a folder without write permission.
  let got = message("(root=$PWD; mkdir -p nimcache/locked && chmod 555 nimcache/locked && cd nimcache/locked && " &
                    "$root/bin/lengi " & options & " $root/" & Folder & program & ")")
  discard execShellCmd("rmdir nimcache/locked")
  result = got.startsWith("2 lengi: cannot create the folder ") and
    got.endsWith(" here, start lengi in a folder with write permission")
if execShellCmd("test $(id -u) -ne 0") == 0:      # root may write everywhere
  check "no write permission", lockedFolder("", "/history.nim"), true
  check "no write permission, Nim 2", lockedFolder("nim", "/nim2/bounds.nim"), true
check "program without its ending", message("bin/lengi " & Folder & "/history"),
  "2 lengi: no folder " & Folder & "/history, for the program use " & Folder & "/history.nim"
check "folder without Leng files", message("bin/lengi src"),
  "2 lengi: no *.c.nif files in src, the compiler writes them to NIMCACHE/c/NAME, a folder for each program"
check "no file", message("bin/lengi nothing.nim"), "2 lengi: no file nothing.nim"
proc firstLine(): string =
  ## Of stderr.
  result = try: readFile(Err).split('\n')[0] except: ""

proc reported(program: string): string =
  ## The first line of the report.
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  discard execShellCmd("bin/lengi --nimony:" & nimony & " " & program & " >" & Out & " 2>" & Err)
  result = firstLine()

proc output(program: string): string =
  discard reported(program)
  result = try: readFile(Out) except: ""

proc notes(program: string; options = ""): string =
  ## The exit code, stdout, and stderr without the lines of the source.
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  result = $execShellCmd("bin/lengi --nimony:" & nimony & " " & options & " " & Folder & "/" & program & " >" & Out &
                         " 2>" & Err) & "\n"
  try:
    result.add readFile(Out)
    for line in splitLines(readFile(Err)):
      if line.len > 0 and not line.contains(" | "): result.add withoutLibraryLines(line) & "\n"
  except: discard

check "failed assert", notes("failed.nim"), """1
4
[Assertion Failure] nobody is there
lengi: a failed check ended the program with exit code 1
  at tests/unit/programs/failed.nim(3, 22)
    inlined from std/assertions.nim
  called from tests/unit/programs/failed.nim(5, 33) in report
  called from tests/unit/programs/failed.nim(7, 1) in the top level of failed.nim
"""
check "failed assert as JSON", notes("failed.nim", "--format:json").contains("{\"note\":\"failed-check\",\"message\":" &
  "\"a failed check ended the program with exit code 1\",\"stack\":[{\"file\":\"tests/unit/programs/failed.nim\",\"line\":3,"),
  true
for (which, line) in [("seq", 6), ("array", 10), ("div", 12), ("do", 22), ("thread", 15)]:
  let text = notes("checks.nim " & which)
  check "failed check " & which, text.startsWith("1\n") and
    text.contains("lengi: a failed check ended the program with exit code 1\n") and
    text.contains("programs/checks.nim(" & $line & ", "), true
check "quit is no failed check", notes("checks.nim quit"), "1\n"

check "intended leak", notes("intended.nim", "--leaks"),
  "0\nhello\nlengi: 1 lost heap block with 16 bytes is marked as intended\n"
check "intended leak as JSON", notes("intended.nim", "--leaks --format:json"),
  "0\nhello\n{\"note\":\"intended-leaks\",\"blocks\":1,\"bytes\":16}\n"
check "intended leaks that belong together", linesOf(Folder & "/leak_intended.nim", "--leaks", ["lengi: "]),
  "lengi: 4 lost heap blocks with 64 bytes in total are marked as intended\n"
check "intended leak beside another one", linesOf(Folder & "/leak_beside_intended.nim", "--leaks", ["lengi: "]), """
lengi: error: leak: heap block of 8 bytes is not reachable and was not freed
lengi: 1 lost heap block with 8 bytes is marked as intended
"""

proc stopped(how: string; options = ""; input = ""): string =
  ## Like `notes`, for a program that gets SIGTERM when it is ready. It is compiled before.
  const Ready = "nimcache/stopped.ready"
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  result = $execShellCmd("{ rm -f " & Ready & "; " & input & "bin/lengi --nimony:" & nimony & " " & options & " " & Folder &
    "/stopped.nim " & how & " >" & Out & " 2>" & Err & " & p=$!; n=0; until [ -s " & Ready & " ] || [ $n -gt 900 ]; do " &
    "sleep 0.1; n=$((n+1)); done; sleep 0.3; kill $p; wait $p; } 2>/dev/null") & "\n"
  try:
    result.add readFile(Out)
    for line in splitLines(readFile(Err)):
      if line.len > 0 and not line.contains(" | "): result.add withoutLibraryLines(line) & "\n"
  except: discard

const Spinning = """
lengi: stopped by SIGTERM
  at tests/unit/programs/stopped.nim(18, 19) in spin
    inlined from std/system/comparisons.nim
  called from tests/unit/programs/stopped.nim(49, 9) in main
  called from tests/unit/programs/stopped.nim(52, 6) in the top level of stopped.nim
"""
check "program that gets SIGINT from itself", notes("stopped.nim itself").startsWith(
  "130\noutput\nlengi: stopped by SIGINT\n"), true
check "stopped program", stopped("spin"), "143\noutput\n" & Spinning
check "stopped program, default action set again", stopped("default").startsWith(
  "143\noutput\nlengi: stopped by SIGTERM\n"), true
check "stopped program with a handler", stopped("handler"), "5\noutput\nsignal 15\n"
check "stopped while it reads", stopped("input", "", "sleep 5 | ").startsWith(
  "143\noutput\nlengi: stopped by SIGTERM\n"), true
let both = stopped("threads")
check "stopped with threads", both.startsWith("143\noutput\nlengi: stopped by SIGTERM\n") and
  both.contains("\n  the main thread waits for the end of thread 1\n") and both.contains("\n  thread 1 runs\n"), true
check "stopped with seeds", stopped("spin", "--many-seeds:3").startsWith(
  "143\noutput\nlengi: stopped during seed 0\nlengi: stopped by SIGTERM\n"), true
check "stopped as JSON", stopped("spin", "--format:json").contains("{\"note\":\"stopped\",\"message\":" &
  "\"stopped by SIGTERM\",\"stack\":[{"), true

const StoppedLeaks = "lengi: error: leak: heap block of 16 bytes is not reachable and was not freed; 2 more leaks of " &
  "the same origin, 32 bytes in total\n"
const NotListed = "lengi: the program was stopped, heap blocks that something still refers to are not listed\n"
check "stopped with --leaks and no lost block", stopped("spin", "--leaks"), "143\noutput\n" & Spinning
let lostAtStop = stopped("leaks", "--leaks")
check "leaks of a stopped program", lostAtStop.startsWith("143\noutput\nlengi: stopped by SIGTERM\n") and
  lostAtStop.contains("\n" & StoppedLeaks) and lostAtStop.endsWith("\n" & NotListed) and
  not lostAtStop.contains("of 8 bytes"), true
let stoppedPlainly = stopped("leaks")
check "leaks of a stopped program without --leaks",
  stoppedPlainly.startsWith("143\noutput\nlengi: stopped by SIGTERM\n") and not stoppedPlainly.contains("lengi: error: leak"), true
check "leaks at the step limit", linesOf(Folder & "/stopped.nim leaks", "--leaks --max-steps:20000", ["lengi: "]),
  "lengi: error: step-limit: stopped after 20000 steps\n" & StoppedLeaks & NotListed
check "no leaks at the step limit", linesOf(Folder & "/stopped.nim spin", "--leaks --max-steps:20000", ["lengi: "]),
  "lengi: error: step-limit: stopped after 20000 steps\n"
check "leaks at the step limit as JSON",
  linesOf(Folder & "/stopped.nim leaks", "--leaks --max-steps:20000 --format:json", ["{\"note\""]),
  "{\"note\":\"leaks-at-stop\"}\n"

check "struct of a header", reported(Folder & "/header.nim"), "lengi: error: unsupported: size of an unknown type: " &
  "field rlim_cur of struct rlimit has 8 bytes in C and 4 in the declaration"
check "header of the program", output(Folder & "/header_own.nim"),
  "24 5 6 9 22\n16 -3 40\n-3 2147483648 -2147483648 24\n"
let elsewhere = message("(cd nimcache && ../bin/lengi lengi/header_own-*/c/*/)")   # its include path is relative
check "header not found", elsewhere.startsWith("103 "), true
const NoHeader = when defined(macosx): "'header_own.h' file not found"   # by clang
                 else: "header_own.h: No such file or directory"
check "message about it", firstLine(), "lengi: error: unsupported: type of variable r: the C compiler " &
  "cannot tell the layout of Record in header_own.h: " & NoHeader
check "slash after the folder", message("bin/lengi nimcache/lengi/header_own-*/c/*/").startsWith("0 "), true
check "two headers with the same names", output(Folder & "/header_both.nim"), "1 5 4 2 7 16\n"
check "constant with a floating-point type", reported(Folder & "/header_float.nim"),
  "lengi: error: unsupported: C variable SCALE: values of a floating-point type cannot be read from a header"

proc askedAbout(header, name: string): Question =
  Question(name: name, header: header, text: "(unsigned long long)(" & name & ")", count: 1)

let missing = [askedAbout("no_such.h", "A"), askedAbout("<errno.h>", "ENOENT"), askedAbout("no_such.h", "B"),
               askedAbout("<errno.h>", "NO_SUCH_NAME")]
let answers = ask(@missing, "nimcache")
check "first question about a missing header", answers.answerTo(missing[0]).problem.contains("no_such.h"), true
check "second question about it", answers.answerTo(missing[2]).problem.contains("no_such.h"), true
check "good question beside it", answers.answerTo(missing[1]).values == @[2'i64], true
check "name that the header does not have", answers.answerTo(missing[3]).problem.contains("NO_SUCH_NAME"), true

let nested = @[askedAbout("<limits.h>", "INT_MAX"),
               askedAbout("../tests/unit/programs/nested_outer.h", "ANY")]
let nestedAnswers = ask(nested, "nimcache")
check "question beside a header with a missing include", nestedAnswers.answerTo(nested[0]).values == @[2147483647'i64], true
check "header with a missing include", nestedAnswers.answerTo(nested[1]).problem.contains("no_such_inner.h"), true
check "error in a copy of the program", linesOf(Folder & "/start_again.nim", "", ["lengi: "]),
  "lengi: error: out-of-bounds: 8-byte read at offset 16 of heap block of 16 bytes\n" &
  "lengi: a child process ended with a report\n"
discard reported("tests/bad/deadlock_order.nim")
let direct = try: readFile(Err) except: ""
check "lengi in lengi", linesOf("src/lengi.nim nimcache/lengi/deadlock_order-*/c/*/", "--leaks", [""]).strip, direct.strip
check "report in it", direct.contains("lengi: error: deadlock"), true
check "C variable", reported("tests/bad/unsupported_c_variable.nim"),
  "lengi: error: unsupported: C variable timezone: the C compiler gives no constant value for it"
const
  Moved = "tests/unit/moved/tmoved.nim"
  MovedReport = "lengi: error: use-after-free: 8-byte write of released heap block of 8 bytes\n"
check "stderr moved away", linesOf(Moved, "", ["before", "hidden", "lengi: "]), "before\n" & MovedReport
check "stderr moved away, seeds", linesOf(Moved, "--many-seeds:2", ["before", "hidden", "lengi: "]),
  "lengi: seed 0 fails\nbefore\n" & MovedReport
check "stderr moved away, history", linesOf(Moved, "--track:1", ["lengi: block"]).split('\n').len == 3, true
check "stderr moved away, JSON", linesOf(Moved, "--format:json", ["{\"kind\":\"use-after-free\""]).len > 0, true
check "stderr moved away, test", lengi("tests/unit/moved"), """101
tests/unit/moved/tmoved.nim: error
1 program: 0 ok, 1 failed, 0 unsupported
"""
check "stderr moved away, report of the test", firstLine(), "before"
check "stderr moved away by a child", linesOf("tests/bad/fork_captured.nim", "--many-seeds:2", ["lengi: "]), """
lengi: seed 0 fails
lengi: error: use-after-free: 8-byte read of released heap block of 8 bytes
lengi: a child process ended with a report
"""
check "hooks", linesOf(Folder & "/uses_hooked.nim", "--hooks", ["lengi: ", "  at ", "  the test ran ", "  x is "]), """
lengi: error: broken-hook: use-after-free: 8-byte read of released heap block of 8 bytes
  at tests/unit/programs/hooked.nim(17, 40) in =copy
  the test ran =copy(x, x), =destroy(x)
  x is the value that the program destroys at tests/unit/programs/uses_hooked.nim(8, 3)
"""
check "hooks, example of the guide", linesOf(Folder & "/copy_self.nim", "--hooks", ["  at ", "  the test ran "]), """
  at tests/unit/programs/copy_self.nim(18, 40) in =copy
  the test ran =copy(x, x), =destroy(x)
"""
const LostKey = """
lengi: error: broken-law: a == b is true, but hash(a) and hash(b) are different
  at tests/unit/programs/lost_key.nim(7, 1) in hash
  `==` is at tests/unit/programs/lost_key.nim(6, 1)
  a is Header(name: "Content-Length"), compared at tests/unit/programs/lost_key.nim(12, 16)
  b is Header(name: "content-length"), compared at tests/unit/programs/lost_key.nim(12, 16)
"""
proc laws(program, options: string): string =
  linesOf(program, "--laws " & options, ["lengi: ", "  at ", "  `==` is ", "  a is ", "  b is ", "  c is "])
check "laws, example of the guide", laws(Folder & "/lost_key.nim", ""), LostKey
check "laws and hooks", laws(Folder & "/lost_key.nim", "--hooks"), LostKey & "lengi: tested the hooks of 0 types with 0 values\n"
check "laws, three values", laws("tests/bad/law_equal_third.nim", ""), """
lengi: error: broken-law: a == b and b == c are true, but a == c is false
  at tests/bad/law_equal_third.nim(6, 1) in ==
  a is Point(x: 0.0, y: 0.0), compared at tests/bad/law_equal_third.nim(9, 13)
  b is Point(x: 0.07, y: 0.0), compared at tests/bad/law_equal_third.nim(9, 13)
  c is Point(x: 0.14, y: 0.0), compared at tests/bad/law_equal_third.nim(9, 27)
"""
check "laws, a test that ends the program", laws("tests/good/laws_ends.nim", ""), """
lengi: tested the laws of 0 procs with 0 values
lengi: == of Id was not tested completely: it uses a variable that is empty at the end of the program
lengi: == of Place was not tested completely: with these values it ends the program
"""
check "laws with --costs", laws(Folder & "/lost_key.nim", "--costs"),
  "lengi: --laws cannot be used with --costs, --track, --inputs, --all-orders, --order, --exclusive or fuzz\n"
const ChangeOfItem = """
lengi: error: changed-param: this write to parameter item discards one that did not go through item
  at tests/unit/programs/swap_in.nim(15, 7) in take
  the other write was at tests/unit/programs/swap_in.nim(10, 45)
  in the call at tests/unit/programs/swap_in.nim(14, 3)
"""
proc changes(options: string; wanted = -1): string =
  linesOf(Folder & "/swap_in.nim", options, ["lengi: ", "  at ", "  the other write", "  in the call"], wanted)
check "exclusive, example of the guide", changes("--exclusive"), ChangeOfItem
check "exclusive with --leaks", changes("--exclusive --leaks"), ChangeOfItem
check "without --exclusive", changes("--leaks", 0), ""
check "exclusive, generic procs", linesOf("tests/good/exclusive_generic.nim", "--exclusive", ["lengi"], 0), ""
check "exclusive, a value that is partly set", linesOf(Folder & "/partly_changed.nim", "--exclusive", ["  the other write"]),
  "  the other write was at tests/unit/programs/partly_changed.nim(11, 3)\n"
check "exclusive with --costs", changes("--exclusive --costs"),
  "lengi: --exclusive cannot be used with --hooks, --laws, --costs, --track, --inputs, --all-orders, --order or fuzz\n"
const BehindName = """
lengi: error: out-of-bounds: 1-byte write at offset 4 of array name of 4 bytes in global s of 8 bytes
  at tests/unit/programs/next_field.nim(7, 3) in the top level of next_field.nim
"""
proc bounds(options: string; wanted = -1): string =
  linesOf(Folder & "/next_field.nim", options, ["lengi: ", "  at "], wanted)
check "array-bounds, example of the guide", bounds("--array-bounds"), BehindName
check "without --array-bounds", bounds("--leaks", 0), ""
for other in ["--leaks", "--exclusive", "--costs", "--hooks", "--laws", "--many-seeds:2", "--track:s", "--all-orders"]:
  check "array-bounds with " & other, $(BehindName in bounds("--array-bounds " & other)), "true"
check "version", $execShellCmd("bin/lengi --version | grep -Eqx 'lengi ([0-9a-f]+(-dirty)?|unknown), built with Nimony ([0-9a-f]+(-dirty)?|unknown)'"), "0"
proc writes(place: string): string =
  ## What `--track` shows of tests/unit/programs/writers.nim.
  linesOf(Folder & "/writers.nim", "--track:" & place, ["lengi: ", "  called from"])

check "writes to a global", writes("limits+8"), """
lengi: limits+8 set to 10 at tests/unit/programs/writers.nim(19, 35) in the initial value of limits
lengi: limits+8 set to 20 at tests/unit/programs/writers.nim(8, 4) in raiseTo
  called from tests/unit/programs/writers.nim(21, 1) in the top level of writers.nim
lengi: limits+8 set to 21 at tests/unit/programs/writers.nim(23, 7) in the top level of writers.nim
"""
check "writes to two variables", writes("step"), """
lengi: variable step of tests/unit/programs/writers.nim(11, 7):
lengi: step was written 6 times, the last 3 were:
lengi: step set to 7 at tests/unit/programs/writers.nim(12, 23) in first
  called from tests/unit/programs/writers.nim(24, 6) in the top level of writers.nim
lengi: step set to 11 at tests/unit/programs/writers.nim(12, 23) in first
  called from tests/unit/programs/writers.nim(24, 6) in the top level of writers.nim
lengi: step set to 16 at tests/unit/programs/writers.nim(12, 23) in first
  called from tests/unit/programs/writers.nim(24, 6) in the top level of writers.nim
lengi: variable step of tests/unit/programs/writers.nim(15, 13):
lengi: step set to 4 at tests/unit/programs/writers.nim(15, 1) in second
  called from tests/unit/programs/writers.nim(24, 16) in the top level of writers.nim
"""
check "a parameter that is an address, and one that is not", writes("l+8"), """
lengi: variable l of tests/unit/programs/writers.nim(7, 14):
lengi: l+8 is behind the end, there are only 8 bytes
lengi: variable l of tests/unit/programs/writers.nim(17, 11):
lengi: l+8 passed as an argument at tests/unit/programs/writers.nim(17, 1) in span
  called from tests/unit/programs/writers.nim(24, 28) in the top level of writers.nim
"""
check "writes to a heap block", writes("4+8"), """
lengi: block 4+8 set to 0 at tests/unit/programs/writers.nim(20, 26) in the top level of writers.nim
lengi: block 4+8 copied from limits+8 at tests/unit/programs/writers.nim(22, 1) in the top level of writers.nim
"""
check "behind the block", writes("4+99"), "lengi: block 4+99 is behind the end, there are only 24 bytes\n"
check "no such variable", writes("nosuch"), "lengi: no variable nosuch was created. A parameter or the variable of a `for` loop may have no memory of its own\n"
for program in ["writer_enum 4+4", "writer_nil 4+0", "writer_index 4+64", "writer_copy 5+8",
                "writer_copymem 4+0"]:
  let at = program.find(' ')
  let place = program.substr(at + 1)
  let file = "tests/bad/" & program.substr(0, at - 1) & ".nim"
  check "place of the value, " & file, linesOf(file, "", ["  see who"]),
    "  see who wrote the value with --track:" & place & "\n"
  check "no hint at the place that is shown, " & file, linesOf(file, "--track:" & place, ["  see who"], 101), ""
for name in ["writer_moved", "writer_constant"]:
  check "a place that is not certain or cannot be tracked, " & name, linesOf("tests/bad/" & name & ".nim", "", ["  see who"], 101), ""
check "bytes of two sources", linesOf("tests/bad/origin_two_sources.nim", "", ["  the unset"], 101), ""
check "a call that was inlined", linesOf(Folder & "/inlined.nim", "", ["  at ", "  called"]), """
  at tests/unit/programs/inlined.nim(4, 12)
  called from tests/unit/programs/inlined.nim(9, 8) in main
  called from tests/unit/programs/inlined.nim(12, 1) in the top level of inlined.nim
"""
discard execShellCmd("bin/lengi --nimony:" & quoteShell(getEnv("NIMONY", "compiler/bin/nimony")) & " " & Folder &
  "/inlined.nim >" & Out & " 2>&1")
check "a message after half a line", (try: readFile(Out) except: "").startsWith("half a line\nlengi: error: "), true
check "calls that repeat", linesOf(Folder & "/mutual.nim", "", ["  ... 7"]),
  "  ... 7 more rounds of these 6 calls\n"
check "another folder and another stderr", linesOf(Folder & "/moves_away.nim", "--costs", ["   12 |", "lengi: costs"]), """
   12 | echo first[]
lengi: costs of the heap blocks by line
"""
check "a folder lib/std of the program", linesOf(Folder & "/lib/std/lost.nim", "--leaks", ["lengi: error"]),
  "lengi: error: leak: heap block of 8 bytes is not reachable and was not freed\n"
check "a reference that was not counted", linesOf(Folder & "/history.nim", "", ["  help: a reference"]).len > 0, true
for option in ["--track:4+x", "--track:+4", "--track:", "--track:-a"]:
  check "wrong place " & option, message("bin/lengi " & option & " tests/unit/programs/writers.nim"),
    "2 lengi: cannot use the option " & option & ", see lengi --help"
const Fails = Folder & "/fails.nim"
check "each allocation fails once",
  linesOf(Fails, "--leaks --fail-allocs", ["lengi: error", "lengi: allocation", "lengi: 10"]),
  """lengi: error: leak: heap block of 8 bytes is not reachable and was not freed
lengi: allocation 2 returned nil at tests/unit/programs/fails.nim(7, 41), called from tests/unit/programs/fails.nim(18, 27)
lengi: 10 allocations at 2 places, 8 runs with a failure: 4 ok, 4 failed, 0 unsupported, 1 different report
"""
check "the command for one failure", linesOf(Fails, "--leaks --fail-allocs", ["lengi: repeat"]).startsWith(
  "lengi: repeat with: lengi --fail-alloc:2 --nimony:"), true
check "one allocation fails", linesOf(Fails, "--leaks --fail-alloc:2", ["lengi: error", "lengi: allocation"]),
  """lengi: error: leak: heap block of 8 bytes is not reachable and was not freed
lengi: allocation 2 returned nil at tests/unit/programs/fails.nim(7, 41), called from tests/unit/programs/fails.nim(18, 27)
"""
check "all allocations fail from one on", linesOf(Fails, "--leaks --fail-allocs-from:3", ["lengi: "]),
  "lengi: allocation 3 and the 3 after it returned nil, the first at tests/unit/programs/fails.nim(5, 41), " &
  "called from tests/unit/programs/fails.nim(18, 27)\n"
check "an allocation that is not reached", linesOf(Fails, "--fail-alloc:99", ["lengi: "]),
  "lengi: allocation 99 was not reached, the program made 10 allocations\n"
check "a limit for the runs", linesOf(Fails, "--leaks --fail-allocs --runs:2", ["lengi: 10"]),
  "lengi: 10 allocations at 2 places, 2 runs with a failure of 8, see --runs: 1 ok, 1 failed, 0 unsupported, " &
  "1 different report\n"
check "without --leaks nothing is found", linesOf(Fails, "--fail-allocs", ["lengi: "]),
  "lengi: 10 allocations at 2 places, 8 runs with a failure: 8 ok, 0 failed, 0 unsupported\n"
check "an exit code above 128 without memory", linesOf(Folder & "/c/no_memory.c", "--fail-allocs", ["lengi: "]),
  "lengi: 1 allocation at 1 place, 2 runs with a failure: 2 ok, 0 failed, 0 unsupported\n"
proc slowReader(): string =
  ## A pipe behind stderr that is full and does not make the program wait.
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  discard execShellCmd("(bin/lengi --nimony:" & nimony & " " & Folder & "/c/full_pipe.c 2>&1 >/dev/null) | (sleep 2; cat) | " &
                       "tr -d x > " & Err)
  result = try: $readFile(Err).contains("lengi: error: use-after-free") except: "no output"
check "a report for a slow reader", slowReader(), "true"
check "each file call fails once",
  linesOf("tests/bad/fail_call_unchecked.nim", "--fail-calls", ["lengi: call", "lengi: 2"]),
  """lengi: call 1 failed, open with errno 24 at tests/bad/fail_call_unchecked.nim(8, 11)
lengi: 2 calls at 2 places, 4 runs with a failure: 2 ok, 2 failed, 0 unsupported, 1 different report
"""
# the field of the file object that is read, and so the address, depends on the version of the standard library
check "the report of a failed file call",
  linesOf("tests/bad/fail_call_unchecked.nim", "--fail-calls", ["lengi: error"]).startsWith("lengi: error: null-access: "), true
check "a run with a failure that waits for ever",
  linesOf("tests/good/fork_threads.nim", "--fail-calls", ["lengi: the run did not end"]).endsWith("and was stopped\n"), true
check "failures and seeds", message("bin/lengi --fail-allocs --many-seeds:2 " & Fails),
  "2 lengi: --fail-allocs and --fail-calls cannot be used with --many-seeds, --inputs, --costs, --track or fuzz"
check "failures and all orders", message("bin/lengi --fail-alloc:1 --all-orders " & Fails),
  "2 lengi: a call that fails cannot be combined with --hooks, --laws, --contracts, --all-orders or --order"
check "a failure and the search for one", message("bin/lengi --fail-alloc:1 --fail-allocs " & Fails),
  "2 lengi: --fail-allocs and --fail-calls choose the call that fails, leave out the option for one call"
check "allocation 0", message("bin/lengi --fail-alloc:0 " & Fails),
  "2 lengi: cannot use the option --fail-alloc:0, see lengi --help"
echo "tcommand: ", errors, " errors"
if errors > 0: quit 1
