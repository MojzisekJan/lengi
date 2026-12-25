## Who wrote a value: a global, two variables with the same name, a parameter, a heap block.
import std/syncio

type Limits = object
  low, high, step: int

proc raiseTo(l: var Limits; high: int) =
  l.high = high

proc first(): int =
  var step = 1
  for i in 1..5: step = step + i
  result = step

proc second(step: int): int = step * 2

proc span(l: Limits): int = l.high - l.low

var limits = Limits(low: 0, high: 10, step: 1)
let p = cast[ptr Limits](alloc0(sizeof(Limits)))
raiseTo limits, 20
p[] = limits
limits.high = p.high + 1
echo first() + second(4) + span(limits)
dealloc p
