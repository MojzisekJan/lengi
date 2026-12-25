# The report of lengi must not be mixed up with an exit code of the program.
import std/syncio
proc toascii(x: cint): cint {.importc, header: "<ctype.h>".}
var x = 200.cint
echo toascii(x)
