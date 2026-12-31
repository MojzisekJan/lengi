# A header of the system declares a function with a type that lengi does not know, as <math.h> of macOS does. Only its
# use would be a problem. The 3 in the first line of the C code says that the lines are from a header of the system.
import std/syncio

var limit {.importc: "emitted_limit", nodecl.}: cint

{.emit: "# 1 \"half.h\" 3\nextern _Float16 half(_Float16);\n# 1 \"own.c\"\nint emitted_limit = 12;".}
echo limit
