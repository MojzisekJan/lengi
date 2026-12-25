# The quotient of the smallest integer and -1 wraps, the remainder is 0, at every width.
import std/syncio

proc quotient(a, b: int): int {.noinline.} = a div b
proc remainder(a, b: int): int {.noinline.} = a mod b
proc quotient8(a, b: int8): int8 {.noinline.} = a div b

echo quotient(low(int), -1) == low(int), " ", remainder(low(int), -1)
echo quotient8(low(int8), -1'i8), " ", quotient(-7, -1)
