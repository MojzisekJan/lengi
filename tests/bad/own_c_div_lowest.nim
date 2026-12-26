# expect: div-by-zero 3 own_c_div_lowest.c
import std/syncio
{.compile: "c/own_c_div_lowest.c".}
proc rest(a, b: cint): cint {.importc: "rest".}
echo rest(low(cint), 7)
echo rest(low(cint), -1)
