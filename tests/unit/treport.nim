## Tests of src/report.nim, and that doc/guide.md explains every kind of error.
## Run it in the root folder of the project.

import std / [syncio, strutils]
import "../../src/values"
import "../../src/report"
import "../../src/marks"

{.feature: "assumeSync".}

var checks = 0
var errors = 0

proc check(cond: bool; what: string) =
  inc checks
  if not cond:
    inc errors
    stderr.write "treport: " & what & "\n"

proc same(got, expected: string) =
  check got == expected, "got\n" & got & "\nexpected\n" & expected

proc content(path: string): string =
  result = ""
  try: result = readFile(path)
  except: discard


proc example(program: string): string =
  ## A test program without its first comment lines.
  result = program
  while result.startsWith("# "): result = result.substr(result.find('\n') + 1)

proc testKinds() =
  let readme = content("doc/guide.md")
  for kind in low(ErrorKind) .. high(ErrorKind):
    let name = $kind
    check Help[kind].len > 0, name & " has no help"
    let start = readme.find("### " & name & "\n")
    check start >= 0, name & " is not in doc/guide.md"
    if start < 0: continue
    let program = content(if kind == Panic: "tests/unit/programs/first_char.nim"   # only with `lengi fuzz` or --inputs
                          elif kind == BrokenHook: "tests/unit/programs/copy_self.nim"   # only if lengi compiles it
                          elif kind == BrokenLaw: "tests/unit/programs/lost_key.nim"
                          elif kind == BrokenContract: "tests/unit/programs/steps.nim"
                          elif kind == ChangedParam: "tests/unit/programs/swap_in.nim"
                          else: "tests/bad/readme_" & name.replace("-", "_") & ".nim")
    if kind == Unreachable: continue   # no Nim program is known that ends like this
    check program.len > 0, name & " has no example"
    check readme.find(example(program), start) >= 0, name & ": the example in doc/guide.md is not the tested one"

proc testNames() =
  same prettyName("`ini", "src/a.nim"), "the top level of a.nim"
  same prettyName("`anonproc", "a.nim"), "an anonymous proc"
  same prettyName("`anonproc`s5", "a.nim"), "an anonymous proc (part 5)"
  same prettyName("twoLoops`init", "a.nim"), "twoLoops (creation)"
  same prettyName("use`body", "a.nim"), "use"
  same prettyName("[]=", "a.nim"), "`[]=`"
  same prettyName("=destroy_ArefSX4eodeX4fbjX2e0X2eX49p9xfll1", "a.nim"), "=destroy of ref NodeObj"
  same prettyName("=destroy_AtupleSstringX2e0X2esysvq0aslAiS64", "a.nim"), "=destroy"
  same prettyName("main", "a.nim"), "main"

proc testText() =
  var r = Report(kind: DoubleFree, msg: "block", stack: @[], omitted: 0, forkedAt: noPos(),
                 origins: @[Origin(event: Freed, callers: @[],
                                  pos: SrcPos(file: "/x/lib/std/system.nim", line: 7'i32, col: 3'i32))])
  r.stack.add Place(pos: SrcPos(file: "/x/lib/std/syncio.nim", line: 5'i32, col: 2'i32), inlinedFrom: noPos(),
                   procName: "write")
  for _ in 0 .. 2:
    r.stack.add Place(pos: SrcPos(file: "no \"such\" file.nim", line: 9'i32, col: 1'i32), inlinedFrom: noPos(),
                     procName: "walk")
  same text(r, false), "lengi: error: double-free: block\n  at std/syncio.nim(5, 2) in write\n" &
    "  called from no \"such\" file.nim(9, 1) in walk\n  ... 2 more calls from the same line\n" &
    "  freed at std/system.nim(7, 3)\n  help: " & Help[DoubleFree] & "\n"
  let j = json(r)
  check j.startsWith("{\"kind\":\"double-free\",\"message\":\"block\",\"stack\":[{\"file\":" &
    "\"/x/lib/std/syncio.nim\""), j
  check j.find("no \\\"such\\\" file.nim") > 0, j
  check j.find(",\"freed\":{\"file\":\"/x/lib/std/system.nim\",\"line\":7,\"col\":3}") > 0, j
  check j.find("\"block\":") < 0, "no heap block"
  r.heapBlock = 12
  check text(r, false).find("\n  see its history with --track:12\n  help: ") > 0, "number of the block in the text"
  check json(r).find(",\"block\":12") > 0, "number of the block in JSON"
  r.place = "limit+8"
  check text(r, false).find("\n  see who wrote the value with --track:limit+8\n") > 0, "place in the text"
  check json(r).find(",\"place\":\"limit+8\"") > 0, "place in JSON"
  r.unset.add Origin(event: Allocated, pos: SrcPos(file: "no.nim", line: 4'i32, col: 7'i32), callers: @[])
  check text(r, false).find("\n  the unset bytes come from the heap block allocated at no.nim(4, 7)\n") > 0, "unset block"
  r.unsetName = "size"
  check text(r, false).find("\n  the unset bytes come from variable size at no.nim(4, 7)\n") > 0, "unset variable"
  check json(r).find(",\"unset\":{\"variable\":\"size\",\"file\":\"no.nim\",\"line\":4,\"col\":7}") > 0, "unset in JSON"
  r.origins.add r.unset[0]
  check text(r, false).find("unset bytes") < 0, "the place is named once"
  check j.endsWith("}\n") and j.find('\n') == j.len - 1, "JSON is one line"

proc testCallers() =
  proc at(line: int): SrcPos = SrcPos(file: "a.nim", line: int32(line), col: 1'i32)
  var r = Report(kind: UseAfterFree, msg: "read", stack: @[], omitted: 0, forkedAt: noPos(),
                 origins: @[Origin(event: Allocated, pos: at(3), callers: @[at(10), at(30)]),
                            Origin(event: Freed, pos: at(3), callers: @[at(11), at(30)])])
  r.stack.add Place(pos: at(12), inlinedFrom: noPos(), procName: "main")
  r.stack.add Place(pos: at(30), inlinedFrom: noPos(), procName: "`ini")
  check text(r, false).find("\n  allocated at a.nim(3, 1)\n  called from a.nim(10, 1)\n  freed at a.nim(3, 1)\n" &
    "  called from a.nim(11, 1)\n  help: ") > 0, "callers without those of the error:\n" & text(r, false)
  check json(r).find(",\"allocated\":{\"file\":\"a.nim\",\"line\":3,\"col\":1,\"callers\":[{\"file\":\"a.nim\"," &
    "\"line\":10,\"col\":1},{\"file\":\"a.nim\",\"line\":30,\"col\":1}]}") > 0, "callers in JSON"
  r.heapBlock = 4
  r.showsHistory = true
  check text(r, false).find("see its history") < 0, "the history is there already"

proc testHistory() =
  let library = Place(pos: SrcPos(file: "/x/lib/std/system.nim", line: 5'i32, col: 2'i32), inlinedFrom: noPos(),
                      procName: "arcDec")
  var places = @[library]
  same eventLine("block 3 freed", places), "lengi: block 3 freed\n"
  places.add Place(pos: SrcPos(file: "a.nim", line: 9'i32, col: 1'i32), inlinedFrom: noPos(), procName: "")
  places.add library
  for line in 10'i32 .. 12'i32:
    places.add Place(pos: SrcPos(file: "a.nim", line: line, col: 3'i32), inlinedFrom: noPos(), procName: "walk")
  same eventLine("block 3 freed", places), "lengi: block 3 freed at a.nim(9, 1)\n  called from a.nim(10, 3) in walk\n" &
    "  called from a.nim(11, 3) in walk\n  called from a.nim(12, 3) in walk\n"

proc testCapture() =
  proc lines(c: CaptureNote): string =
    let r = Report(kind: Leak, msg: "cycle", stack: @[], omitted: 0, forkedAt: noPos(), origins: @[], capture: c)
    let all = text(r, false)
    result = all.substr(all.find('\n') + 1, all.find("  help: ") - 1)
  var c = CaptureNote(heapBlock: 4, owner: "make", variable: "", target: 0, holder: "", holderBlock: 0, procName: "",
                      pos: noPos(), captures: false, sameBlock: false)
  let first = "  block 4 holds the variables of make that closures capture\n"
  same lines(c), first
  check json(Report(kind: Leak, msg: "cycle", capture: c)).find(",\"closure\":{\"block\":4,\"owner\":\"make\"}") > 0,
    "environment alone in JSON"
  c.variable = "b"
  c.target = 5
  same lines(c), first & "  its variable b refers to block 5\n"
  c.holderBlock = 7
  c.procName = "`anonproc"
  c.pos = SrcPos(file: "no.nim", line: 9'i32, col: 15'i32)
  c.sameBlock = true
  same lines(c), first & "  its variable b refers to block 5, and block 7 holds the closure at no.nim(9, 15), " &
    "which keeps block 4 alive\n"
  c.holder = "b.onClick"
  c.captures = true
  same lines(c), first & "  the closure at no.nim(9, 15) captures b, and b.onClick holds this closure\n"
  check json(Report(kind: Leak, msg: "cycle", capture: c)).find(",\"variable\":\"b\",\"target\":5,\"holderBlock\":7," &
    "\"holder\":\"b.onClick\",\"proc\":\"an anonymous proc\",\"captures\":true,\"file\":\"no.nim\",\"line\":9,\"col\":15}") > 0,
    "closure in JSON"
  c.procName = "clicked"
  c.owner = "`tlstmt"
  c.holderBlock = 4
  same lines(c), "  block 4 holds the variables of the top level that closures capture\n" &
    "  its variable b holds the closure clicked at no.nim(9, 15), which uses these variables too\n"
  check text(Report(kind: Leak, msg: "cycle"), false).find("closure") < 0, "no line without such a block"
  check json(Report(kind: Leak, msg: "cycle")).find("closure") < 0, "no field without such a block"

proc testMarks() =
  let text = "a = b()  # lengi: intended leak\n" &              # 1
             "  ## lengi: intended leak, for the cache\n" &      # 2 and 3
             "c()\n" &
             "d()  # no lengi: intended leak\n" &
             "e \"#x\"  #lengi: intended leak\n" &             # 5
             "lengi: intended leak\n" &
             "f \"# lengi: intended leak\"\n" &                 # 7
             "g \"\\\"# lengi: intended leak\", '\"', 1'i32  # lengi: intended leak\n" &   # 8
             "h r\"\\\"  # lengi: intended leak\n" &             # 9
             "i \"\"\"# lengi: intended leak\n" &              # 10 to 12 are one string
             "# lengi: intended leak\n" &
             "# lengi: intended leak \"\"\"  # lengi: intended leak\n" &
             "j '\\''  # lengi: intended leak"
  check marksIn(text) == @[1, 2, 3, 5, 8, 9, 12, 13], "marks of intended leaks"

proc testPrintable() =
  same printable("řádek\ta \e[1m\x7f\n"), "řádek\ta \\x1b[1m\\x7f\\x0a"
  same printable("\xff\xc3"), "\\xff\\xc3"
  same printable("\xc2\x9b\xed\xa0\x80€"), "\\xc2\\x9b\\xed\\xa0\\x80€"
  var s = ""
  addJson s, "ř\xff\e€\xe2\x82"
  same s, "\"ř\\\\xff\\u001b€\\\\xe2\\\\x82\""

testKinds()
testNames()
testPrintable()
testMarks()
testCapture()
testText()
testCallers()
testHistory()
echo "treport: ", checks, " checks, ", errors, " errors"
quit(if errors > 0: 1 else: 0)
