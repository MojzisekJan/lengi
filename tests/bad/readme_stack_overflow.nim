# expect: stack-overflow 3
import std/syncio
proc sum(n: int): int = n + sum(n - 1)
echo sum(10)
