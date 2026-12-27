# expect: broken-contract 6
# lengi: --contracts
import std/syncio
{.feature: "externalProofs".}

proc clampTo(x, most: int): int {.ensures: result <= most and result <= x.} =
  if x > most: most + 1 else: x

echo clampTo(2, 5)
echo clampTo(7, 5)
