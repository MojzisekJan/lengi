# expect: broken-contract 9
# lengi: --contracts
import std/syncio

proc part(total, of1: int): int {.requires: of1 > 0 and total >= of1.} = total div of1

proc show(total, of1: int) =
  # The caller is wrong, and the report has its line.
  echo part(total, of1)

show 6, 3
show 2, 4
