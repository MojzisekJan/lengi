# Functions of the C library that lengi has as C text, in a program without C files.
import std/syncio
{.passC: "-Wno-incompatible-function-pointer-types".}     # clang wants `const` for the pointers of `compare`
proc qsort(base: pointer; count, size: csize_t; compare: proc (a, b: pointer): cint {.cdecl.}) {.
  importc, header: "<stdlib.h>".}
proc lround(x: float): clong {.importc, header: "<math.h>".}
proc getline(line: ptr nil cstring; room: ptr csize_t; file: pointer): int {.importc, header: "<stdio.h>".}
proc free(p: nil pointer) {.importc, header: "<stdlib.h>".}
var input {.importc: "stdin", header: "<stdio.h>".}: pointer
var optind {.importc, header: "<unistd.h>".}: cint

proc compare(a, b: pointer): cint {.cdecl.} = cast[ptr cint](a)[] - cast[ptr cint](b)[]

var numbers = [3.cint, 1, 2]
qsort addr numbers[0], 3, 4, compare
echo numbers[0], numbers[1], numbers[2], " ", lround(2.5), " ", optind
var line: nil cstring = nil
var room: csize_t = 0
echo getline(addr line, addr room, input)
free cast[nil pointer](line)
