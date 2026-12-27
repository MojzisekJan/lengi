## Two modules have a routine of the same name.
import std / syncio
from lists import nil

iterator upTo(n: int): int {.requires: n > 1.} =
  for i in 0 ..< n: yield i

proc show(n: int) =
  for i in lists.upTo(n): echo i
  for i in upTo(n): echo i

show 2
show 1
