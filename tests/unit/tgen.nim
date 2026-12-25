## The generator of random programs is repeatable, and its options have an effect. `gen compare` checks the programs.
import std / syncio
import "../../tools/gen/routines"

{.feature: "assumeSync".}

var errors = 0

proc check(cond: bool; what: string) =
  if not cond:
    inc errors
    stderr.write "tgen: " & what & "\n"

proc text(seed: uint64; size: int; without: seq[string]): string = joined(generate(seed, size, without))

for seed in 1'u64 .. 50'u64:
  let first = text(seed, 6, @[])
  check first == text(seed, 6, @[]), "seed " & $seed & " gives two different programs"
  check first != text(seed + 1'u64, 6, @[]), "seed " & $seed & " gives the same program as the next one"
check text(1'u64, 6, @[]) != text(1'u64, 6, @["ref"]), "--without has no effect"
check text(1'u64, 6, @[]) != text(1'u64, 12, @[]), "--size has no effect"

if errors > 0: quit "tgen: " & $errors & " failed"
echo "tgen: ok"
