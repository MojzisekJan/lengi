## `lengi same OLD NEW`: looks for an input for which two programs differ, in what they write to stdout, in the exit
## code, or because lengi reports an error in only one of them.
##
## The search is the one of `fuzz.nim`, for the old program. The new one runs in a second process of lengi that waits
## for inputs, the `Follower`. So each program is loaded once, and both runs of an input begin behind the start of the
## modules. An input is kept for more changes if it does something new in one of the two.
##
## The two processes share memory for the result and the trace of a run, and files for its input and output. A byte in
## a pipe says that the other one can go on.

import std / [syncio, strutils, monotimes]
import platform, values, messages, trace, inputs, fuzz, report

type
  Answer = object
    result: RunResult
    hasRead: bool            ## the program has read from stdin
    until: int64             ## when the run is stopped

  Link* = object
    ## What both processes have.
    answer: unchecked ptr Answer
    trace: TracePtr
    input, output, err: int32
    ask, reply: array[2, int32]      ## pipes, the end to read first

  Follower* = ref object of Batch
    link: Link

  Side = object
    ## What a program did.
    name: string
    output, err: string
    result: RunResult

  Difference = enum
    Same, Output, ExitCode, Report

  Comparer* = ref object of Fuzzer
    link: Link
    newKnown: seq[uint8]
    old, new: Side
    difference: Difference
    differing: string          ## the input that has just shown a difference
    differingOutput: string    ## of the old program
    changes: bool              ## the old program does not repeat its output
    hasRead: bool              ## one of the programs has read from stdin
    unread: int                ## runs with an input that nobody has read

proc hostPipe(ends: pointer): int32 {.importc: "pipe", header: "<unistd.h>".}
proc hostRead(fd: int32; p: pointer; n: int): int {.importc: "read", header: "<unistd.h>".}
proc hostWrite(fd: int32; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc hostClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}
proc hostSeek(fd: int32; offset: int; whence: int32): int {.importc: "lseek", header: "<unistd.h>".}

proc newLink*(link: var Link): bool =
  ## Before the second process is made. The numbers are high, so the programs do not notice the files.
  link = Link(answer: cast[unchecked ptr Answer](sharedMemory(sizeof(Answer))),
              trace: cast[TracePtr](sharedMemory(sizeof(Trace))),
              input: highFile(hostMemoryFile()), output: highFile(hostMemoryFile()), err: highFile(hostMemoryFile()),
              ask: [-1'i32, -1'i32], reply: [-1'i32, -1'i32])
  var ends = [-1'i32, -1'i32]
  result = link.answer != nil and link.trace != nil and link.input >= 0'i32 and link.output >= 0'i32 and link.err >= 0'i32
  if result: result = hostPipe(addr ends[0]) == 0'i32
  link.ask = [highFile(ends[0]), highFile(ends[1])]
  if result: result = hostPipe(addr ends[0]) == 0'i32
  link.reply = [highFile(ends[0]), highFile(ends[1])]
  if result: result = link.ask[0] >= 0'i32 and link.ask[1] >= 0'i32 and link.reply[0] >= 0'i32 and link.reply[1] >= 0'i32

proc close(link: Link) =
  for file in [link.input, link.output, link.err, link.ask[0], link.ask[1], link.reply[0], link.reply[1]]:
    if file >= 0'i32: discard hostClose(file)

proc keepEnds*(link: var Link; isFollower: bool) =
  ## After the `fork`. Each process sees the end of the other one, because nobody else has its end of the pipe.
  let other = if isFollower: [link.ask[1], link.reply[0]] else: [link.ask[0], link.reply[1]]
  for file in other: discard hostClose(file)
  if isFollower:
    link.ask[1] = -1'i32
    link.reply[0] = -1'i32
  else:
    link.ask[0] = -1'i32
    link.reply[1] = -1'i32

proc signal(fd: int32) =
  var byte = 1'u8
  discard hostWrite(fd, addr byte, 1)

proc wait(fd: int32): bool =
  ## False if the other process is gone.
  var byte = 0'u8
  result = hostRead(fd, addr byte, 1) == 1

# The process of the new program

proc newFollower*(link: Link): Follower =
  Follower(shared: nil, trace: link.trace, asFile: false, isRun: false, link: link)

method runNext*(b: Follower): bool =
  var r = default(RunResult)
  if finishRun(b, r):
    b.link.answer.result = r
    b.link.answer.hasRead = b.asFile or hostSeek(b.input, 0, 1'i32) > 0
    replace b.link.output, contents(b.output)
    replace b.link.err, contents(b.err)
    signal b.link.reply[1]
  if not wait(b.link.ask[0]): quit 0
  b.until = b.link.answer.until
  result = startRun(b, contents(b.link.input))
  if result: close b.link

# The process of the old one

proc newComparer*(link: Link; old, new: string): Comparer =
  ## `setUp` has to follow.
  let side = Side(name: "", output: "", err: "", result: default(RunResult))
  result = Comparer(link: link, newKnown: newSeq[uint8](Counters), old: side, new: side, difference: Same, differing: "",
                    differingOutput: "", changes: false, hasRead: false, unread: 0)
  result.old.name = old
  result.new.name = new

method addPairs*(f: Comparer; numbers: var seq[NumberPair]; texts: var seq[TextPair]) =
  ## What the new program compared can be what the old one does not know.
  for pair in numbersOf(f.link.trace): numbers.add pair
  for pair in textsOf(f.link.trace): texts.add pair

method leave*(f: Comparer) = close f.link

proc kindOf(s: Side): string =
  ## Of the error, "" if there is none.
  const Mark = "lengi: error: "
  result = ""
  if s.result.verdict != Failing: return
  for line in plain(s.err).splitLines():
    let at = line.find(Mark)
    if at >= 0:
      let rest = line.substr(at + Mark.len)
      return rest.substr(0, rest.find(':') - 1)
  result = verdictText(s.result)

proc compare(old, new: Side): Difference =
  ## The place of an error does not count, it is another file.
  let a = kindOf(old)
  let b = kindOf(new)
  if a != b: Report
  elif a.len > 0: Same           # the output ends somewhere
  elif old.result.code != new.result.code: ExitCode
  elif old.output != new.output: Output
  else: Same

method inspect*(f: Comparer; text: string; r: var RunResult) =
  ## Runs the new program with the same input.
  f.old.result = r
  f.old.output = contents(f.output)
  f.old.err = contents(f.err)
  if f.differing == text and f.difference != Same and f.old.output != f.differingOutput: f.changes = true
  if r.stopped: return
  replace f.link.input, text
  reset f.link.trace
  f.link.answer.until = f.until
  signal f.link.ask[1]
  if not wait(f.link.reply[0]): quit 2       # it has said why
  f.new.result = f.link.answer.result
  f.new.output = contents(f.link.output)
  f.new.err = contents(f.link.err)
  if addNew(f.newKnown, f.link.trace, f.branches): f.isNew = true
  if f.new.result.stopped:
    r.stopped = true
    return
  if text.len > 0:
    if f.asFile or f.link.answer.hasRead or hostSeek(f.input, 0, 1'i32) > 0: f.hasRead = true
    else: inc f.unread
  if Unknown in [r.verdict, f.new.result.verdict]:
    if r.verdict != Unknown:      # `judge` shows it
      r = f.new.result
      replace f.output, f.new.output
      replace f.err, f.new.err
    return
  let isLimited = kindOf(f.old) == "step-limit"
  let now = if isLimited: Same else: compare(f.old, f.new)
  if now == Same:
    r.verdict = Passed
    return
  f.difference = now
  f.differing = text
  f.differingOutput = f.old.output
  r.verdict = Failing
  r.key = addHash(HashStart, "difference " & $ord(now)) or 1'u64

proc ending(s: Side): string =
  let kind = kindOf(s)
  result = if kind.len > 0: s.name & " ends with the report " & kind else: s.name & " ends with exit code " & $s.result.code

proc firstDifference(a, b: string; old, new: var string): int =
  ## The number of the first line that is not the same, and both lines.
  let x = a.split('\n')
  let y = b.split('\n')
  var i = 0
  while i < x.len and i < y.len and x[i] == y[i]: inc i
  old = if i < x.len: shown(x[i]) else: "no such line"
  new = if i < y.len: shown(y[i]) else: "no such line"
  result = i + 1

method showFound*(f: Comparer) =
  if f.changes:
    stderr.write "lengi: " & f.old.name & " has written something else in two runs with the input " & shown(f.current) &
      ", so there is nothing to compare\n"
    flushFile stderr
    quit 2
  if f.difference == Output:
    var old, new = ""
    let line = firstDifference(f.old.output, f.new.output, old, new)
    let width = max(f.old.name.len, f.new.name.len)
    stderr.write "lengi: the outputs differ in line " & $line & "\n  " &
      f.old.name & repeat(' ', width - f.old.name.len) & "  " & old & "\n  " &
      f.new.name & repeat(' ', width - f.new.name.len) & "  " & new & "\n"
  else:
    stderr.write "lengi: " & ending(f.old) & ", " & ending(f.new) & "\n"
    if f.difference == Report: stderr.write (if kindOf(f.new).len > 0: f.new.err else: f.old.err)

method isUseless*(f: Comparer): bool =
  ## No input makes a difference if nobody reads it.
  const Tries = 3
  not f.hasRead and f.unread >= Tries

method lastWords*(f: Comparer): string =
  if isUseless(f): "lengi: no difference. Neither program reads stdin, so other inputs change nothing. "
  else: "lengi: no difference. "
