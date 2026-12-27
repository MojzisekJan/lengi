## The list of switches between threads that `--shortest` and `--switches` print after a run: each place where the run left
## the usual way, and between them where a thread waited or ended.

import std / [strutils]
import values, messages, report

type
  Turn* = object
    text*, after*: string    ## before and behind the place
    pos*: SrcPos
    chosen*: bool        ## by the plan, not because a thread had to wait

  Turns* = object
    list: seq[Turn]
    waits: int

const MostWaits = 40     ## with more of them only the choices are shown

proc initTurns*(): Turns = Turns(list: @[], waits: 0)

proc add*(t: var Turns; turn: Turn) =
  if not turn.chosen:
    inc t.waits
    if t.waits > MostWaits: return
  t.list.add turn

proc source(pos: SrcPos): string =
  ## The line without the spaces around it.
  result = ""
  if sourceLine(pos, result): result = printable(result.strip())

proc text(t: Turns): string =
  let all = t.waits <= MostWaits
  var number = 0
  result = ""
  for turn in t.list:
    if not (turn.chosen or all): continue
    if turn.chosen: inc number
    result.add (if turn.chosen: align($number, 5) & ". " else: "       ") & turn.text
    if turn.pos.file.len > 0: result.add " " & show(turn.pos)
    result.add turn.after & "\n"
    let line = source(turn.pos)
    if turn.chosen and line.len > 0: result.add "         " & line & "\n"
  if number == 0: result = "lengi: the usual order of the threads, without a choice:\n" & result
  else: result = "lengi: the order of the threads, choices have a number:\n" & result
  if not all: result.add "       " & $t.waits & " switches where a thread waited or ended are left out\n"

proc json(t: Turns): string =
  result = "{\"note\":\"switches\",\"steps\":["
  for i in 0 ..< t.list.len:
    if i > 0: result.add ","
    result.add "{\"text\":"
    addJson result, t.list[i].text & (if t.list[i].pos.file.len > 0: " " & show(t.list[i].pos) else: "") &
      t.list[i].after
    result.add ",\"chosen\":" & (if t.list[i].chosen: "true" else: "false")
    if t.list[i].pos.file.len > 0:
      result.add ","
      addPos result, t.list[i].pos
    result.add "}"
  result.add "],\"waits\":" & $t.waits & "}\n"

proc print*(t: Turns; style: Style) =
  if t.list.len > 0: writeMessage(if style.json: json(t) else: text(t))
