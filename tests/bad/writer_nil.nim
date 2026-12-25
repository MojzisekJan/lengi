# expect: null-access 24
import std/syncio

type
  Buffer = object
    data: nil pointer
  Session = object
    id: int
    buffer: nil ptr Buffer

proc `=wasMoved`(s: var Session) = s.buffer = nil

proc `=destroy`(s: Session) =
  let buffer = s.buffer
  if buffer != nil:
    dealloc buffer.data
    buffer.data = nil

proc `=copy`(dest: var Session; source: Session) {.error.}

proc serve(id: int; buffer: ptr Buffer) =
  let s = Session(id: id, buffer: buffer)
  let count = cast[ptr int](buffer.data)
  count[] = s.id

proc main =
  let shared = cast[ptr Buffer](alloc0(sizeof(Buffer)))
  shared.data = alloc0(sizeof(int))
  serve 1, shared
  echo "first session done"
  serve 2, shared
  dealloc shared

main()
