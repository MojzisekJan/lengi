# expect: bad-call 8
# `%ld` reads 8 bytes, a cint has 4. The rest of the register is not defined.
import std/syncio
proc printf(format: cstring): cint {.importc: "printf", varargs, header: "<stdio.h>".}

proc main(n: cint) =
  discard printf("%d ", n)
  discard printf("%ld\n", n)

main(3)
