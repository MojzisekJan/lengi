## For `--array-bounds`: the arrays inside of objects that a pointer was made from.
##
## Such a pointer has an id of its own, that of a part. `memory.nim` finds the part behind the id, compares the access
## with its bounds, and goes on with the id that the pointer to the object had. Everything that asks for the allocation
## of a pointer gets the real one from `settled`.
##
## Two pointers to the same array may have different ids, because only a few parts are looked up. The pointer can be
## anywhere in memory, so an id is used again only when no pointer has it any more, see `forgetIds` in `memory.nim`.

import values

type
  Part* = object
    id*: AllocId
    source*: AllocId     ## the id of the pointer that led to the object, never another part
    start*, size*: uint64
    rest*: uint64        ## bytes from the start of the array to the end of its object
    isFree*: bool        ## nothing has the id

  Parts* = object
    on*: bool
    list*: seq[Part]
    recent: seq[int32]   ## numbers in `list` by a hash of the array, -1 for a free place
    free: seq[int32]
    made: int            ## how many since the last look for free ones
    limit: int           ## of `made`

const
  Waiting = 8192
  Recent = 1024          ## a power of two

proc initParts*(): Parts = Parts(on: false, list: @[], recent: @[], free: @[], made: 0, limit: Waiting)

proc forgetRecent(p: var Parts) =
  p.recent = newSeq[int32](Recent)
  for i in 0 ..< Recent: p.recent[i] = -1'i32

proc start*(p: var Parts) =
  p.on = true
  forgetRecent p

proc placeOf(start, size: uint64): int {.inline.} =
  int(((start + size * 31'u64) * 0x9E3779B97F4A7C15'u64) shr 48) and (Recent - 1)

proc find*(p: Parts; x: Part): int =
  ## The number of the same part, or -1.
  result = int(p.recent[placeOf(x.start, x.size)])
  if result >= 0:
    let y = p.list[result]
    if y.start != x.start or y.size != x.size or y.rest != x.rest or y.source != x.source: result = -1

proc takeFree*(p: var Parts): int =
  ## The number of a part whose id can be used again, or -1.
  if p.free.len == 0: return -1
  result = int(p.free.pop())

proc put*(p: var Parts; i: int; x: Part) =
  if i == p.list.len: p.list.add x
  else: p.list[i] = x
  p.recent[placeOf(x.start, x.size)] = int32(i)
  inc p.made

proc wantsFree*(p: Parts): bool {.inline.} = p.free.len == 0 and p.made >= p.limit

proc release*(p: var Parts; used: seq[bool]; work: int) =
  ## `used`: by the number of the part. `work` is what it took to find them, the next time comes after as many parts.
  for i in 0 ..< p.list.len:
    if not used[i] and not p.list[i].isFree:
      p.list[i].isFree = true
      p.free.add int32(i)
  forgetRecent p
  p.made = 0
  p.limit = max(Waiting, work div 8)
