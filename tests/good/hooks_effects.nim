# lengi: --hooks --leaks
## Hooks that print, count, close a descriptor, take a lock, write a file or keep blocks for later. None of the calls that
## `--hooks` adds may be seen by the program.
{.feature: "assumeSync".}
import std / [syncio, locks]
from std / posix / posix import open, close, write, O_RDONLY, O_WRONLY

proc openFile(flags: cint): cint =
  var name = "/dev/null"
  result = open(name.toCString, flags)

type
  Loud = object
    p: unchecked ptr int
  Handle = object
    fd: cint
  Locked = object
    p: unchecked ptr int
  Pooled = object
    p: unchecked ptr array[2, int]
  Writer = object
    p: unchecked ptr int

var
  live = 0
  lock: Lock
  pool: array[2, unchecked ptr array[2, int]]
  sink: cint

proc `=destroy`(x: Loud) {.noinline.} =
  if x.p != nil:
    echo "destroy ", x.p[]
    dec live
    dealloc x.p

proc `=wasMoved`(x: var Loud) {.noinline.} = x.p = nil

proc newLoud(n: int): Loud =
  result = Loud(p: cast[unchecked ptr int](alloc(sizeof(int))))
  result.p[] = n
  inc live

proc `=dup`(x: Loud): Loud {.nodestroy, noinline.} =
  result = Loud(p: nil)
  if x.p != nil:
    echo "dup ", x.p[]
    result = newLoud(x.p[] + 1)

proc `=copy`(dest: var Loud; src: Loud) {.nodestroy, noinline.} =
  if dest.p != src.p:
    `=destroy`(dest)
    dest = `=dup`(src)

proc `=destroy`(x: Handle) {.noinline.} =
  if x.fd >= 0: discard close(x.fd)

proc `=wasMoved`(x: var Handle) {.noinline.} = x.fd = cint(-1)
proc `=copy`(dest: var Handle; src: Handle) {.error.}
proc `=dup`(x: Handle): Handle {.error.}

proc `=destroy`(x: Locked) {.noinline.} =
  if x.p != nil:
    acquire lock
    dec x.p[]
    let last = x.p[] == 0
    release lock
    if last: dealloc x.p

proc `=wasMoved`(x: var Locked) {.noinline.} = x.p = nil

proc `=dup`(x: Locked): Locked {.nodestroy, noinline.} =
  result = Locked(p: x.p)
  if x.p != nil:
    acquire lock
    inc x.p[]
    release lock

proc `=copy`(dest: var Locked; src: Locked) {.nodestroy, noinline.} =
  let copied = `=dup`(src)
  `=destroy`(dest)
  dest.p = copied.p

proc `=destroy`(x: Pooled) {.noinline.} =
  if x.p != nil:
    for i in 0 ..< pool.len:
      if pool[i] == nil:
        pool[i] = x.p
        return
    dealloc x.p

proc `=wasMoved`(x: var Pooled) {.noinline.} = x.p = nil

proc newPooled(n: int): Pooled =
  result = Pooled(p: nil)
  for i in 0 ..< pool.len:
    if pool[i] != nil:
      result.p = pool[i]
      pool[i] = nil
      break
  if result.p == nil: result.p = cast[unchecked ptr array[2, int]](alloc(16))
  result.p[][0] = n
  result.p[][1] = n

proc `=dup`(x: Pooled): Pooled {.nodestroy, noinline.} =
  result = Pooled(p: nil)
  if x.p != nil: result = newPooled(x.p[][0])

proc `=copy`(dest: var Pooled; src: Pooled) {.nodestroy, noinline.} =
  if dest.p != src.p:
    `=destroy`(dest)
    dest = `=dup`(src)

proc `=destroy`(x: Writer) {.noinline.} =
  if x.p != nil:
    discard write(sink, x.p, 8)
    dealloc x.p

proc `=wasMoved`(x: var Writer) {.noinline.} = x.p = nil
proc `=copy`(dest: var Writer; src: Writer) {.error.}
proc `=dup`(x: Writer): Writer {.error.}

proc main() =
  initLock lock
  sink = openFile(O_WRONLY)
  for i in 1 .. 3:
    let a = newLoud(10 * i)
    var b = a
    b = newLoud(5)
    b = a
    echo b.p[], " live ", live
  for i in 1 .. 2:
    let h = Handle(fd: openFile(O_RDONLY))
    echo h.fd >= 0
  let one = Locked(p: cast[unchecked ptr int](alloc(sizeof(int))))
  one.p[] = 1
  let two = one
  echo two.p[]
  for i in 1 .. 3:
    let p = newPooled(i)
    var q = p
    q = newPooled(7)
    echo p.p[][1] + q.p[][0]
  let w = Writer(p: cast[unchecked ptr int](alloc0(sizeof(int))))
  echo w.p[]

main()
echo "live ", live
for i in 0 ..< pool.len:
  if pool[i] != nil:
    dealloc pool[i]
    pool[i] = nil
