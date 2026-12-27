## `--shortest`: the few choices of a failing run without which the error does not come.
##
## A run with threads differs from the usual one by its choices, see switches.nim. The run that failed is repeated with
## all of its choices, and then with fewer and fewer of them as long as the same error comes. Large parts are left out
## first, then smaller ones, at last each choice alone. So no single one of those that remain can be left out, but there
## may be an error with fewer choices that is reached in another way.
##
## Each try is a run in a process of its own. The number of runs has a limit, and the time as well. If the time does not
## run out, the result is the same each time.

import std / [syncio, strutils, monotimes]
import values, messages, modules, capture, signals, switches, eval, orders

type
  Shortening = object
    program: Program
    args: seq[string]
    opts: Options
    notes: ptr Notes
    key: string            ## what a try has to end with
    best: seq[Choice]
    runs: int
    seconds: int
    start: int64
    timeUp: bool

const MostRuns = 1000

proc cSeek(fd: int32; offset: int; whence: int32): int {.importc: "lseek", header: "<unistd.h>".}

proc keyOf(ending: Ending; errors: string): string =
  ## Two runs with the same key have found the same error.
  result = $ending.code
  for line in splitLines(errors):
    if result.contains('\n'): return result & line       # the place
    if line.contains("lengi: error: ") or line.contains("lengi: leak"):
      result.add "\n"
      for c in line:
        if c notin {'0'..'9'}: result.add c

proc planned(opts: Options; choices: seq[Choice]): Options =
  result = opts
  if opts.orders.mode == Off: result.switches = text(choices)
  else:
    let all = if opts.orders.plan.endsWith(",all"): ",all" else: ""
    result.orders.plan = text(choices) & all

proc runWith(s: var Shortening; choices: seq[Choice]; opts: Options; c: var Capture; ending: var Ending): string =
  ## Returns "" or the error message.
  const Patience = 60_000_000_000'i64       # a run that waits for something outside of the program
  discard cSeek(0'i32, 0, 0'i32)
  c = default(Capture)
  s.notes.count = 0
  result = startCapture(c)
  if result.len == 0 and c.pid == 0'i32: leaveCapture run(s.program, s.args, planned(opts, choices))
  var late = false
  if result.len == 0: result = endCaptureWithin(c, ending, Patience, late)
  inc s.runs

proc stillFails(s: var Shortening; choices: seq[Choice]): bool =
  ## If so, the choices that the run has met are the best ones now. Some may have lost their place.
  var c = default(Capture)
  var ending = default(Ending)
  let opts = s.opts
  let problem = runWith(s, choices, opts, c, ending)
  result = problem.len == 0 and keyOf(ending, errorsOf(c)) == s.key and not isFull(s.notes[])
  close c
  if result: s.best = choices(s.notes[])

proc isOver(s: var Shortening): bool =
  s.timeUp = s.timeUp or s.seconds > 0 and ticks(getMonoTime()) - s.start >= int64(s.seconds) * 1_000_000_000'i64
  result = s.timeUp or s.runs >= MostRuns or passedStop() != 0'i32

proc leaveOut(s: var Shortening): bool =
  ## Until no single choice can be left out. False at a limit.
  result = true
  if s.best.len == 0 or stillFails(s, @[]): return
  var onlyThreads: seq[Choice] = @[]        # easier to understand than older values
  for c in s.best:
    if c.kind in {OnStop, OnAtomic, OnTurn}: onlyThreads.add c
  if onlyThreads.len < s.best.len: discard stillFails(s, onlyThreads)
  var size = max(s.best.len div 2, 1)
  while true:
    var changed = false
    var last = s.best.len       # from the end, because later choices often depend on the earlier ones
    while last > 0:
      if isOver(s): return false
      let first = max(last - size, 0)
      var fewer: seq[Choice] = @[]
      for i in 0 ..< s.best.len:
        if i < first or i >= last: fewer.add s.best[i]
      let before = s.best.len
      if stillFails(s, fewer):
        changed = true
        last = min(first, s.best.len)
      else: last = first
      if s.best.len > before: return      # cannot be, the choices are a part of those that were asked for
    if size > 1: size = size div 2
    elif not changed: return

proc showAll(c: Capture) =
  if not show(c): writeMessage "lengi: the output of the run could not be shown completely\n"

proc command(opts: Options): string =
  if opts.orders.mode == Off: "--seed:" & $opts.seed & " --switches:" & opts.switches
  elif opts.seed == 0: "--order:" & opts.orders.plan
  else: "--seed:" & $opts.seed & " --order:" & opts.orders.plan

proc shorten*(p: Program; args: seq[string]; opts: Options; found: Ending; notes: ptr Notes; seconds: int;
              c: var Capture): Ending =
  ## `opts` are those of the run that has failed, `notes` has its choices, `c` has its output, which
  ## is shown if the error does not come again.
  result = found
  let all = choices(notes[])
  var s = Shortening(program: p, args: args, opts: opts, notes: notes, key: "", best: all, runs: 0,
                     seconds: seconds, start: ticks(getMonoTime()), timeUp: false)
  s.opts.style.json = false
  s.opts.orders.notes = opts.notes
  var again = default(Capture)
  var ending = default(Ending)
  let own = s.opts
  let problem = runWith(s, all, own, again, ending)
  s.key = keyOf(ending, errorsOf(again))
  let steps = s.notes.steps
  let isSame = problem.len == 0 and ending.code == found.code and ending.finding == found.finding and
    (opts.style.json or s.key == keyOf(found, errorsOf(c)))
  close again
  if not isSame or isFull(s.notes[]):
    stderr.write "lengi: the error does not come again with the same switches of the threads, they cannot be reduced\n"
    showAll c
    return
  s.best = choices(s.notes[])
  if s.opts.maxSteps == 0'i64 or s.opts.orders.mode != Off:
    s.opts.maxSteps = 10'i64 * steps + 100_000'i64      # without its switch a thread may wait in a loop for ever
  let before = s.best.len
  let complete = leaveOut(s)
  let stop = passedStop()
  if stop != 0'i32: endBy stop
  var last = planned(opts, s.best)
  last.tellsTurns = true
  last.orders.notes = opts.notes
  let best = s.best
  let failed = runWith(s, best, last, again, ending)
  if failed.len > 0:
    stderr.write "lengi: " & failed & "\n"
    return
  stderr.write "lengi: the error needs " & plural(s.best.len, "choice") & " of " & $before &
    (if complete: "" elif s.timeUp: ", or fewer: the time limit is " & plural(seconds, "second")
     else: ", or fewer: the limit is " & plural(MostRuns, "run")) &
    ", repeat with " & command(last) & "\n"
  showAll again
  close again
  result = ending
