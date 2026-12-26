# Values of a C file that are computed once, and built-in functions.
import std/syncio
{.compile: "c/c_values.c".}
proc run() {.importc: "c_values".}
run()
proc writeNothing() {.importc: "c_write_nothing".}
writeNothing()
proc bitValues() {.importc: "c_bit_values".}
bitValues()
proc aligned(n: cint): cint {.importc: "c_aligned".}
echo aligned(4)
