## Which copies of heap blocks were needed, for `--costs`.
##
## A copy is needed when the original or the copy changes while the other one is still there. Otherwise one of them is
## released first, and moving the block or lending it would have done the same. The first of these events decides.

import std / tables
import values

type
  Copy = object
    id, source: AllocId    ## `source` is `NoAlloc` while it is not known
    site: int32
    filled: int            ## the copy has its contents up to here

  Copies* = object
    byId: Table[int32, Copy]
    bySource: Table[int32, seq[AllocId]]

proc initCopies*(): Copies =
  Copies(byId: initTable[int32, Copy](), bySource: initTable[int32, seq[AllocId]]())

proc begin*(c: var Copies; id: AllocId; site: int32) =
  c.byId[int32(id)] = Copy(id: id, source: NoAlloc, site: site, filled: 0)

proc isCopy*(c: Copies; id: AllocId): bool = c.byId.contains(int32(id))

proc isInvolved*(c: Copies; id: AllocId): bool = c.isCopy(id) or c.bySource.contains(int32(id))

proc fills*(c: var Copies; id: AllocId; offset, size: int; isFirst: var bool): bool =
  ## The copy gets its contents from the start to the end. Any other store is a change.
  result = false
  isFirst = false
  if not c.isCopy(id): return
  var copy = c.byId.getOrDefault(int32(id))
  if offset < copy.filled: return
  isFirst = copy.filled == 0
  copy.filled = offset + size
  c.byId[int32(id)] = copy
  result = true

proc setSource*(c: var Copies; id, source: AllocId) =
  var copy = c.byId.getOrDefault(int32(id))
  copy.source = source
  c.byId[int32(id)] = copy
  var others = c.bySource.getOrDefault(int32(source))
  others.add id
  c.bySource[int32(source)] = others

proc forget*(c: var Copies; id: AllocId; undecided: var seq[int32]) =
  ## The block has changed or is gone. The pairs it belongs to are decided, `undecided` gets the places of their copies.
  ## A copy with an unknown source is left out.
  if c.isCopy(id):
    let copy = c.byId.getOrDefault(int32(id))
    c.byId.del int32(id)
    if copy.source != NoAlloc:
      undecided.add copy.site
      var others: seq[AllocId] = @[]
      for other in c.bySource.getOrDefault(int32(copy.source)):
        if other != id: others.add other
      if others.len > 0: c.bySource[int32(copy.source)] = others
      else: c.bySource.del int32(copy.source)
  if c.bySource.contains(int32(id)):
    for other in c.bySource.getOrDefault(int32(id)):
      undecided.add c.byId.getOrDefault(int32(other)).site
      c.byId.del int32(other)
    c.bySource.del int32(id)
