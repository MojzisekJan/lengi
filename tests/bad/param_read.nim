# expect: changed-param 15
# lengi: --exclusive
import std / syncio

# The closure sets the variable that `count` stands for.

type
  Count = object
    calls, sum: int

proc addAll(count: var Count; numbers: seq[int]; reset: proc () {.closure.}) {.noinline.} =
  for n in numbers:
    if n == 0: reset()
    inc count.calls
    count.sum = count.sum + n

proc main() =
  var total = Count(calls: 0, sum: 0)
  let reset = proc () {.closure.} = total.sum = 7
  addAll total, @[1, 2, 0, 3], reset
  echo total.calls, " ", total.sum

main()
