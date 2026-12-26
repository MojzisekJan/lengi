## Copies of values for `--laws`. The program goes on and changes or frees what it has compared, so a value is saved
## with all heap blocks that it leads to. The copy is no part of the memory of the program. Only the process that runs a test
## puts it back there.
##
## Two values can lead to the same block. If its content was the same both times, they share it in the test too.

import std / [tables, strutils]
import values, code, memory, modules, layout, laws, arithmetic, cmath

const
  MostBlocks = 200
  MostBytes = 16 * 1024
  MostText = 2000

proc mix(h: var uint64; x: uint64) =
  h = (h xor x) * 0x100000001b3'u64
  h = h xor (h shr 29)

type
  Saver = object
    m: Machine
    value: SavedValue
    index: Table[int, int32]     ## of the blocks, by allocation
    bytes: int
    failed: bool

proc saveBlock(s: var Saver; start: Pointer; size: int; id: AllocId; follow: bool): int32

proc target(s: var Saver; p: Pointer): int32 =
  ## The number of the block that `p` points into.
  let id = settled(s.m.mem, p).prov
  result = s.index.getOrDefault(int(id), 0'i32)
  if result > 0'i32: return
  if not isAlive(s.m.mem, id):
    s.failed = true
    return
  var base, size = 0'u64
  bounds s.m.mem, id, base, size
  case classOf(s.m.mem, id)
  of HeapBlock: result = saveBlock(s, Pointer(address: base, prov: id), int(size), id, true)
  of ConstData: result = saveBlock(s, Pointer(address: base, prov: id), int(min(size, 4096'u64)), id, false)
  of Global, ProcAddr: result = saveBlock(s, Pointer(address: base, prov: id), 0, id, false)
  of StackVar, Lent, ArrayPart: s.failed = true      # it may be gone before the test

proc saveCell(s: var Saver; at: Pointer; size: int; follow: bool): SavedCell =
  result = SavedCell(bits: 0'u64, target: 0'i32, init: 0'u8)
  var v = unset()
  if size == 8 and not loadScalar(s.m.mem, at, 8, 1, v).failed and v.init:
    result.bits = v.bits
    result.init = 0xff'u8
    if v.prov != NoAlloc and follow and not s.failed: result.target = target(s, toPointer(v))
    return
  for i in 0 ..< size:
    v = unset()
    if loadScalar(s.m.mem, at + i, 1, 1, v).failed or not v.init: continue
    if v.prov != NoAlloc: s.failed = true      # a part of a pointer
    result.bits = result.bits or (v.bits and 0xff'u64) shl uint64(8 * i)
    result.init = result.init or uint8(1'u32 shl uint32(i))

proc saveBlock(s: var Saver; start: Pointer; size: int; id: AllocId; follow: bool): int32 =
  s.bytes += size
  if s.bytes > MostBytes or s.value.blocks.len >= MostBlocks:
    s.failed = true
    return 0'i32
  result = int32(s.value.blocks.len)
  s.value.blocks.add SavedBlock(base: start.address, size: size, prov: (if follow: NoAlloc else: id), key: 0'u64,
                                cells: @[])
  if id != NoAlloc: s.index[int(id)] = result
  var cells = newSeq[SavedCell]((size + 7) div 8)
  var key = 0xcbf29ce484222325'u64
  mix key, start.address
  var word = 0'u64
  let counted = id != NoAlloc and countWord(s.m.mem, id, word)
  for i in 0 ..< cells.len:
    if s.failed: return
    cells[i] = saveCell(s, start + 8 * i, min(8, size - 8 * i), follow)
    if i > 0 or not counted:      # the count of references is no part of the content
      mix key, cells[i].bits
      if cells[i].target > 0'i32: mix key, s.value.blocks[int(cells[i].target)].key
  s.value.blocks[int(result)].cells = cells
  s.value.blocks[int(result)].key = key

proc save*(m: Machine; v: Scalar; inMemory: bool; size: int; dest: var SavedValue): bool =
  ## `inMemory`: `v` is the address of the value. False if the value cannot be saved.
  var s = Saver(m: m, value: SavedValue(blocks: @[], text: "", site: NoSite, hashed: false),
                index: initTable[int, int32](), bytes: 0, failed: false)
  if inMemory: discard saveBlock(s, toPointer(v), size, NoAlloc, true)
  else:
    s.value.blocks.add SavedBlock(base: 0'u64, size: size, prov: NoAlloc, key: 0'u64, cells: @[])
    var cell = SavedCell(bits: v.bits, target: 0'i32, init: 0xff'u8)
    if v.prov != NoAlloc: cell.target = target(s, toPointer(v))
    s.value.blocks[0].cells = @[cell]
  result = not s.failed
  if result: dest = s.value

proc sameValue*(a, b: SavedValue): bool =
  ## The same content, in the same heap blocks.
  if a.text != b.text or a.blocks.len != b.blocks.len: return false
  for i in 1 ..< a.blocks.len:
    if a.blocks[i].key != b.blocks[i].key: return false
  result = true

proc fill(m: Machine; v: SavedValue; number: int; dest: Pointer; places: seq[Pointer]) =
  let cells = v.blocks[number].cells
  for i in 0 ..< cells.len:
    let at = dest + 8 * i
    if cells[i].target > 0'i32:
      let t = int(cells[i].target)
      discard storeScalar(m.mem, at, 8, 8, toScalar(places[t] + cast[int](cells[i].bits - v.blocks[t].base)))
    elif cells[i].init == 0xff'u8:
      discard storeScalar(m.mem, at, 8, 8, Scalar(bits: cells[i].bits, prov: NoAlloc, init: true))
    else:
      for n in 0 ..< 8:
        if ((uint32(cells[i].init) shr uint32(n)) and 1'u32) != 0'u32:
          discard storeScalar(m.mem, at + n, 1, 1, number(int((cells[i].bits shr uint64(8 * n)) and 0xff'u64)))

proc restore*(m: Machine; v: SavedValue; shared: var Table[uint64, Pointer]; dest: var array[2, Pointer]) =
  ## Puts the blocks into the memory, and the value itself at two different addresses.
  let site = newSite(m.mem, "value", noPos())
  let size = max(v.blocks[0].size, 8)
  dest = [allocate(m.mem, size, 16, StackVar, site), allocate(m.mem, size, 16, StackVar, site)]
  var places = @[dest[0]]
  var isNew = @[true]
  for i in 1 ..< v.blocks.len:
    let b = addr v.blocks[i]
    isNew.add b.prov == NoAlloc and not shared.hasKey(b.key)
    if b.prov != NoAlloc: places.add Pointer(address: b.base, prov: b.prov)
    else:
      if isNew[i]: shared[b.key] = allocate(m.mem, max(b.size, 8), 16, HeapBlock, site)
      places.add shared.getOrDefault(b.key, nilPointer())
  for i in 0 ..< places.len:
    if isNew[i]: fill m, v, i, places[i], places
  fill m, v, 0, dest[1], places

proc closeGlobals*(m: Machine) =
  ## For the test at the end of the program, which has destroyed or emptied the containers in its global variables. A proc
  ## that uses one of them ends with a report in the test, and its answer does not count.
  let site = newSite(m.mem, "the end of the program", noPos())
  let globals = m.globals
  for sym, g in pairs(globals):
    if cursorIsNil(g.ty.cur) or not isAlive(m.mem, g.address.prov): continue
    if classOf(m.mem, g.address.prov) != Global or libraryPart(posOf(m.prog, findDecl(m.prog, sym)).file) >= 0: continue
    if typeInfo(m.layout, g.ty.cur).class in {AggT, TypeClass.PtrT}:
      discard release(m.mem, g.address, Global, site)

type
  Printer = object
    m: Machine
    text: string
    nan: bool         ## some float is no number
    left: int         ## parts that may still be visited

proc add(p: var Printer; s: string) =
  if p.text.len < MostText: p.text.add s

proc bytesAt(v: SavedValue; at, off, size: int; dest: var uint64): bool =
  ## Up to 8 bytes that do not cross a border of 8.
  let i = off div 8
  let shift = off mod 8
  if at >= v.blocks.len or i >= v.blocks[at].cells.len: return false
  let c = v.blocks[at].cells[i]
  let mask = ((1'u32 shl uint32(size)) - 1'u32) shl uint32(shift)
  dest = c.bits shr uint64(8 * shift)
  if size < 8: dest = dest and ((1'u64 shl uint64(8 * size)) - 1'u64)
  result = (uint32(c.init) and mask) == mask

proc nameOf(p: Printer; s: SymId): string =
  result = p.m.prog.pool.symString(s)
  let dot = result.find('.')
  if dot > 0: result = result.substr(0, dot - 1)

proc addText(p: var Printer; v: SavedValue; at, off: int) =
  ## Of a `string`, see `fetchString` in eval.nim.
  const
    Inline = 14
    Header = 24
  var first, len, address = 0'u64
  if not bytesAt(v, at, off, 1, first):
    add p, "unset"
    return
  var place = off + 1
  var here = at
  len = first
  if first > uint64(Inline):
    let cell = (off + 8) div 8
    if not bytesAt(v, at, off + 8, 8, address) or v.blocks[at].cells[cell].target == 0'i32: return
    here = int(v.blocks[at].cells[cell].target)
    place = int(address - v.blocks[here].base) + Header
    if not bytesAt(v, here, place - Header, 8, len): return
  add p, "\""
  for i in 0 ..< int(min(len, uint64(MostText))):
    var c = 0'u64
    if bytesAt(v, here, place + i, 1, c):
      let ch = chr(int(c and 0xff'u64))
      add p, (if ch == '"': "\\\"" else: $ch)
  add p, "\""

proc addEnum(p: var Printer; body: Cursor; x: int64) =
  var f = sub(body)
  skip f
  while f.hasMore:
    if f.substructureKind == EfldU and enumValue(f) == x:
      add p, nameOf(p, symId(sub(f), p.m.prog.pool))
      return
    skip f
  add p, $x

proc show(p: var Printer; v: SavedValue; typ: Cursor; at, off, depth: int)

proc addFields(p: var Printer; v: SavedValue; typ: Cursor; at, off, depth: int; names: bool; some: var bool) =
  let base = baseType(p.m.layout, typ, 1)
  if not cursorIsNil(base): addFields p, v, base, at, off, depth, names, some
  var last = 0
  for f in objectFields(p.m.layout, typ):
    let name = nameOf(p, f.sym)
    if name.startsWith("vt") and p.m.prog.pool.symString(f.sym).startsWith("vt.00"): continue
    if f.offset < last or f.bitWidth > 0: continue      # another branch of a `case` object
    last = f.offset + max(typeInfo(p.m.layout, f.typ).size, 0)
    if some: add p, ", "
    some = true
    if names: add p, name & ": "
    show p, v, f.typ, at, off + f.offset, depth

proc addItems(p: var Printer; v: SavedValue; elem: Cursor; at, off, count, depth: int) =
  let size = typeInfo(p.m.layout, elem).size
  add p, "["
  for i in 0 ..< count:
    if p.left <= 0: break
    if i > 0: add p, ", "
    show p, v, elem, at, off + i * size, depth
  add p, "]"

proc showSeq(p: var Printer; v: SavedValue; typ: Cursor; at, off, depth: int) =
  let fields = objectFields(p.m.layout, typ)
  var len, data = 0'u64
  add p, "@"
  if fields.len < 2 or not bytesAt(v, at, off, 8, len) or not bytesAt(v, at, off + 8, 8, data): return
  let target = int(v.blocks[at].cells[(off + 8) div 8].target)
  if len == 0'u64 or target == 0: add p, "[]"
  else:
    addItems p, v, elemType(p.m.layout, fields[1].typ), target, int(data - v.blocks[target].base), int(len), depth

proc showPointer(p: var Printer; v: SavedValue; typ: Cursor; at, off, depth: int) =
  const Deepest = 6
  var bits = 0'u64
  let cell = off div 8
  if not bytesAt(v, at, off, 8, bits): add p, "unset"
  elif bits == 0'u64: add p, "nil"
  else:
    let target = int(v.blocks[at].cells[cell].target)
    let to = elemType(p.m.layout, typ)
    let isRef = to.kind == Symbol and p.m.prog.pool.symString(symId(to, p.m.prog.pool)).startsWith("`t.0.IAref")
    if not isRef or target == 0 or v.blocks[target].prov != NoAlloc: add p, "a pointer"
    elif depth >= Deepest: add p, "..."
    else:
      for f in objectFields(p.m.layout, to):
        if p.m.prog.pool.symString(f.sym).startsWith("d.00"):
          show p, v, f.typ, target, int(bits - v.blocks[target].base) + f.offset, depth + 1

proc show(p: var Printer; v: SavedValue; typ: Cursor; at, off, depth: int) =
  dec p.left
  if p.left <= 0: return
  let info = typeInfo(p.m.layout, typ)
  let name = if typ.kind == Symbol: p.m.prog.pool.symString(symId(typ, p.m.prog.pool)) else: ""
  if name.startsWith("string.0."):
    addText p, v, at, off
    return
  case info.class
  of AggT:
    if name.startsWith("seq.0."): showSeq p, v, typ, at, off, depth
    else:
      let isTuple = name.startsWith("`t.0.IAtuple")
      if not isTuple: add p, nameOf(p, symId(typ, p.m.prog.pool))
      add p, "("
      var some = false
      addFields p, v, typ, at, off, depth, not isTuple, some
      add p, ")"
  of TypeClass.ArrayT: addItems p, v, elemType(p.m.layout, typ), at, off, arrayLen(p.m.layout, typ), depth
  of TypeClass.PtrT: showPointer p, v, typ, at, off, depth
  of ProcT: add p, "a proc"
  of IntT, UIntT, FloatT, CharT, TypeClass.BoolT:
    var bits = 0'u64
    if info.size > 8 or not bytesAt(v, at, off, info.size, bits):
      add p, "unset"
      return
    let body = resolve(p.m.layout, typ)
    case info.class
    of FloatT:
      let s = Scalar(bits: bits, prov: NoAlloc, init: true)
      let x = if info.size == 4: float64(asF32(s)) else: asF64(s)
      if x != x: p.nan = true
      add p, $x
    of CharT: add p, "'" & $chr(int(bits and 0xff'u64)) & "'"
    of TypeClass.BoolT: add p, (if bits != 0'u64: "true" else: "false")
    else:
      let x = cast[int64](canonical(bits, (if info.class == IntT: info.size else: -info.size)))
      if not cursorIsNil(body) and body.typeKind == EnumT: addEnum p, body, x
      elif info.class == UIntT: add p, $cast[uint64](x)
      else: add p, $x
  else: add p, "?"

proc describe*(m: Machine; v: var SavedValue; typ: Cursor): bool =
  ## Sets the text. False if some float of the value is not a number: then `==` is false by definition.
  var p = Printer(m: m, text: "", nan: false, left: 5000)
  show p, v, typ, 0, 0, 0
  v.text = p.text
  result = not p.nan

proc shortText*(v: SavedValue): string =
  const Most = 160
  result = v.text
  if result.len > Most: result = result.substr(0, Most - 1) & "..."
