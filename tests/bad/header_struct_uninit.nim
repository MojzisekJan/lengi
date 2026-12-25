# expect: uninit-use 10
import std/syncio

type Timespec {.importc: "struct timespec", header: "<time.h>".} = object
  tv_sec, tv_nsec: int

proc main() =
  let t = cast[ptr Timespec](alloc(sizeof(Timespec)))
  t.tv_sec = 1
  if t.tv_nsec > 0: echo "late"
  dealloc t

main()
