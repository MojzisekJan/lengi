# exit: 3
# Procs with a result whose last statement never comes back.
import std/syncio

proc give(code: int) {.noreturn, noinline.} =
  echo "code ", code
  quit code

proc sign(n: int): int {.noinline.} =
  if n > 0: return 1
  if n < 0: return -1
  give 3

proc first(n: int): int {.noinline.} =
  while true:
    if sign(n) > 0: return n

echo sign(5), " ", sign(-5), " ", first(2)
echo sign(0)
