# expect: changed-param 17
# lengi: --exclusive
import std / syncio

# `adjust` writes to the field twice, once through `entry` and once through the ref. The first one is lost.

type
  Entry = object
    amount: int
  Ledger = ref object
    entries: seq[Entry]

proc adjust(entry: var Entry; ledger: Ledger) {.noinline.} =
  let old = entry.amount
  if old > 0:
    ledger.entries[0].amount = 50
    entry.amount = old + 1

let ledger = Ledger(entries: @[Entry(amount: 1)])
adjust ledger.entries[0], ledger
echo ledger.entries[0].amount
