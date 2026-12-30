## Which copies of heap blocks were needed, for `--costs`.
##
## A copy is needed when the original or the copy changes while the other one is still there. Otherwise one of them is
## released first, and moving the block or lending it would have done the same. The first of these events decides.

import std / tables
import values

type
  Copy = object
    id, source: AllocId    ## `source` is `NoAlloc` while it is not known
    before, after: AllocId ## the other copies of the same source, a list
    site: int32
    filled: int            ## the copy has its contents up to here

  Copies* = object
    byId: Table[int32, Copy]
    first: Table[int32, AllocId]     ## of the list, by source

proc initCopies*(): Copies =
  Copies(byId: initTable[int32, Copy](), first: initTable[int32, AllocId]())

proc isCopy*(c: Copies; id: AllocId): bool = c.byId.contains(int32(id))

proc isInvolved*(c: Copies; id: AllocId): bool = c.isCopy(id) or c.first.contains(int32(id))

proc link(c: var Copies; before, after: AllocId; source: AllocId) =
  ## Makes two copies of the source neighbours. `NoAlloc` is the end of the list.
  if before != NoAlloc: c.byId.getOrQuit(int32(before)).after = after
  elif after != NoAlloc: c.first[int32(source)] = after
  else: c.first.del int32(source)
  if after != NoAlloc: c.byId.getOrQuit(int32(after)).before = before

proc remove(c: var Copies; copy: Copy) =
  if copy.source != NoAlloc: link c, copy.before, copy.after, copy.source
  c.byId.del int32(copy.id)

proc begin*(c: var Copies; id: AllocId; site: int32) =
  if c.isCopy(id):
    let old = c.byId.getOrQuit(int32(id))
    remove c, old
  c.byId[int32(id)] = Copy(id: id, source: NoAlloc, before: NoAlloc, after: NoAlloc, site: site, filled: 0)

proc fills*(c: var Copies; id: AllocId; offset, size: int; isFirst: var bool): bool =
  ## The copy gets its contents from the start to the end. Any other store is a change.
  result = false
  isFirst = false
  if not c.isCopy(id): return
  let filled = c.byId.getOrQuit(int32(id)).filled
  if offset < filled: return
  isFirst = filled == 0
  c.byId.getOrQuit(int32(id)).filled = offset + size
  result = true

proc setSource*(c: var Copies; id, source: AllocId) =
  ## Of a copy that has none yet.
  if not c.isCopy(id) or c.byId.getOrQuit(int32(id)).source != NoAlloc: return
  let next = c.first.getOrDefault(int32(source), NoAlloc)
  c.byId.getOrQuit(int32(id)).source = source
  link c, id, next, source
  link c, NoAlloc, id, source

proc forget*(c: var Copies; id: AllocId; undecided: var seq[int32]) =
  ## The block has changed or is gone. The pairs it belongs to are decided, `undecided` gets the places of their copies.
  ## A copy with an unknown source is left out.
  if c.isCopy(id):
    let copy = c.byId.getOrQuit(int32(id))
    if copy.source != NoAlloc: undecided.add copy.site
    remove c, copy
  var other = c.first.getOrDefault(int32(id), NoAlloc)
  c.first.del int32(id)
  while other != NoAlloc:
    let copy = c.byId.getOrQuit(int32(other))
    undecided.add copy.site
    c.byId.del int32(other)
    other = copy.after
