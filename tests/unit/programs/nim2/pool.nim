# The threads of the pool write a global of the library without a lock. The report names the proc in the library.
import std/threadpool
proc next(x: int): int = x + 1
var sum = 0
for round in 1 .. 20:
  var r: array[4, FlowVar[int]]
  for i in 0 .. 3: r[i] = spawn next(i)
  for x in r: sum += ^x
echo sum
