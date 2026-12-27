## Which proc the executed steps belong to, for `--budget`. The code of each proc begins and ends with a note, see
## `countsCalls` in code.nim.
##
## Steps are calls and jumps backwards. Those of a proc of the standard library, and of a hook that the compiler has
## made, belong to the proc of the program that called it.

import std / tables
import values

type
  Call = object
    depth: int             ## of its frame
    owner: int32           ## index in `procs`, -1 for the library before any proc of the program

  Called* = object
    name*: string          ## "" for the top level of a module
    pos*: SrcPos
    isOwn*: bool           ## written in the program
    steps*: int            ## without those of the procs that it called

  Calls* = object
    procs*: seq[Called]
    ids: Table[int, int32]
    running: seq[seq[Call]]    ## by thread
    counted: seq[int64]        ## by thread: its steps that have an owner

proc initCalls*(): Calls = Calls(procs: @[], ids: initTable[int, int32](), running: @[], counted: @[])

proc idOf*(c: Calls; key: int): int32 = c.ids.getOrDefault(key, -1'i32)
  ## Of a proc, `key` is its address. -1 before `addProc`.

proc addProc*(c: var Calls; key: int; p: Called): int32 =
  result = int32(c.procs.len)
  c.ids[key] = result
  c.procs.add p

proc charge(c: var Calls; thread: int; steps: int64) =
  ## `steps`: all that the thread has done.
  let top = c.running[thread].len - 1
  if top >= 0 and c.running[thread][top].owner >= 0'i32:
    c.procs[int(c.running[thread][top].owner)].steps += int(steps - c.counted[thread])
  c.counted[thread] = steps

proc drop(c: var Calls; thread, depth: int) =
  ## A frame may be gone without a note, for example after `pthread_exit`.
  while c.running[thread].len > 0 and c.running[thread][c.running[thread].len - 1].depth >= depth:
    discard c.running[thread].pop()

proc begins*(c: var Calls; thread, depth: int; id: int32; steps: int64) =
  while c.running.len <= thread:
    c.running.add @[]
    c.counted.add 0'i64
  charge c, thread, steps
  drop c, thread, depth
  var owner = id
  if not c.procs[int(id)].isOwn:
    let top = c.running[thread].len - 1
    owner = if top >= 0: c.running[thread][top].owner else: -1'i32
  c.running[thread].add Call(depth: depth, owner: owner)

proc ends*(c: var Calls; thread, depth: int; steps: int64) =
  if thread >= c.running.len: return
  charge c, thread, steps
  drop c, thread, depth
