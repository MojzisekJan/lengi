import std/syncio
proc collatz(n: int): int =
  result = n
  while result != 1:
    result = if result mod 2 == 0: result div 2 else: 3 * result - 1
echo collatz(4)
echo collatz(5)
