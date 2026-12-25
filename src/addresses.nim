## Finds the allocation at an address, for pointers whose allocation is not known. Few programs have such pointers, so
## nothing is recorded before the first question.

import std / algorithm
import "values"

type
  Entry = object
    base, size: uint64
    id: AllocId

  AddressIndex* = object
    entries: seq[Entry]   ## in the order of the addresses
    limit: int
    active*: bool         ## the entries are complete

proc initAddressIndex*(): AddressIndex = AddressIndex(entries: @[], limit: 0, active: false)

proc add*(x: var AddressIndex; base, size: uint64; id: AllocId) =
  ## New allocations are always behind the others, so the order stays. An empty one has its first address. Entries of
  ## released allocations stay. At twice the entries of the last `finish` and 1000 more, the index is dropped, and the
  ## caller builds it again at the next question.
  if x.entries.len < x.limit: x.entries.add Entry(base: base, size: max(size, 1'u64), id: id)
  else:
    x.entries = @[]
    x.active = false

proc start*(x: var AddressIndex) =
  ## Before all allocations are added, in any order.
  x.active = true
  x.limit = high(int)

proc finish*(x: var AddressIndex) =
  ## After that.
  x.entries.sort proc (a, b: Entry): int = (if a.base < b.base: -1 elif a.base > b.base: 1 else: 0)
  x.limit = 2 * x.entries.len + 1000

proc find*(x: AddressIndex; address: uint64): AllocId =
  ## `NoAlloc` when no entry has the address. A released allocation can be missing.
  var first = 0
  var last = x.entries.len     # the entries before `first` begin at or below the address, those from `last` above it
  while first < last:
    let middle = (first + last) shr 1
    if x.entries[middle].base <= address: first = middle + 1
    else: last = middle
  if first > 0 and address - x.entries[first-1].base < x.entries[first-1].size: x.entries[first-1].id
  else: NoAlloc
