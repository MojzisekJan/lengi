# expect: unsupported 5
import std/syncio
proc toascii(x: cint): cint {.importc, header: "<ctype.h>".}
var x = 200.cint
echo toascii(x)
