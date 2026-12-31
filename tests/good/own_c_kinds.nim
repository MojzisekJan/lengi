# Variable arguments of all kinds, from C and from Nim, read as what they are.
import std/syncio
{.compile: "c/own_c_kinds.c".}
proc add(types: cstring): cdouble {.importc: "add", varargs.}
proc formatTo(to: pointer; size: culong; format: cstring) {.importc: "format_to", varargs.}
proc allKinds(): cdouble {.importc: "all_kinds".}
proc printf(format: cstring): cint {.importc: "printf", varargs, header: "<stdio.h>".}

type Color = enum red, green, blue

proc main(n: int; small: int8; yes: bool; letter: char; half: float32; color: Color; p: nil pointer) =
  discard printf("%d %d %c %.2f %d\n", small, yes, letter, half, color)
  discard printf("%ld %lld %d %zu\n", n, n, n, csize_t(n))
  discard printf("%ld %lld %d\n", 5, 6, 7)
  discard printf("%d %s %.1f|%x\n", p == nil, cstring"text", 1.0, uint32(255))
  echo add("ilds", small, n, half, cstring"abc")
  echo add("iil", yes, letter, 12)
  var to {.noinit.}: array[40, char]
  formatTo(addr to[0], culong(40), "%ld %.1f %s %p", n, half, cstring"x", p)
  echo cast[cstring](addr to[0])
  echo allKinds()

main(3, -4'i8, true, 'z', 0.5'f32, blue, nil)
