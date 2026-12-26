# Divisions by -1 in C whose result fits.
import std/syncio
{.compile: "c/c_div_edges.c".}
proc wide(a, b: cint): clonglong {.importc: "wide".}
proc narrow(a, b: cshort): cint {.importc: "narrow".}
proc plain(a, b: cuint): cuint {.importc: "plain".}
proc next(a, b: cint): cint {.importc: "next".}
echo wide(low(cint), -1)
echo narrow(low(cshort), -1)
echo plain(0x80000000'u32, 0xffffffff'u32)
echo next(low(cint), -1)
