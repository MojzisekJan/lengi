# Destructors run once on every way out of a proc.
import std/syncio

type Trace = object
  name: string

proc `=destroy`(t: Trace) =
  if t.name.len > 0:
    echo "destroy ", t.name
  `=destroy`(t.name)

proc `=wasMoved`(t: var Trace) =
  `=wasMoved`(t.name)

proc `=copy`(dest: var Trace; src: Trace) {.error.}
proc `=dup`(src: Trace): Trace {.error.}

proc work(n: int): int =
  let a {.used.} = Trace(name: "a")
  if n == 0: return 0
  let b {.used.} = Trace(name: "b with a name that is on the heap")
  for i in 0..5:
    let c {.used.} = Trace(name: "c")
    if i == n: return i
    if i == 1: break
  block inner:
    let d {.used.} = Trace(name: "d")
    if n == 7: break inner
    echo "end of the block"
  result = -1

for n in [0, 1, 5, 7]:
  echo "work ", n
  echo work(n)
