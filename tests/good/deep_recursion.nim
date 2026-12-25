# Thousands of frames, each with an own array on the stack.
import std/syncio

proc depth(n: int): int {.noinline.} =
  var local = [n, n + 1, n + 2, n + 3]
  if n == 0: return local[3]
  result = depth(n - 1) + local[n mod 4] - n

proc ackermann(m, n: int): int =
  if m == 0: n + 1
  elif n == 0: ackermann(m - 1, 1)
  else: ackermann(m - 1, ackermann(m, n - 1))

echo depth(8000)
echo ackermann(2, 60)
