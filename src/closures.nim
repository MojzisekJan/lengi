## For the report of a lost cycle: finds the block in it that holds the variables which closures captured, and says
## which variable leads around the cycle and which closure keeps the block alive.
##
## The compiler moves the captured variables of a proc NAME into an object of the type `NAME`env`, with a field `VAR`f`
## for each of them and a field `up`f` for the block of the proc around it. Such a block points to the constant
## `NAME`env`vt` behind its counts. A closure is a proc and a pointer to the block, in two words next to each other.
## No name of the program has a backquote, so a block with this pointer and the size of the type is one for sure.
##
## Heap blocks have no types. The type of the block gives those of its fields, a field with a pointer gives the type of
## the next block, and so on along the cycle. Where the types end or allow two answers, the name is left out.

import std / [tables, strutils]
import values, memory, modules, layout, code, report

const
  VtEnd = "`env`vt"
  FieldEnd = "`f"
  UpLink = "up"
  Levels = 8        ## parents of an object and steps along a cycle that are looked at

type
  Env = object
    typ: Cursor     ## the name in the declaration of its type, a nil cursor if the block is none
    start: int      ## where the object begins in the block
    owner: string

  EnvTypes* = Table[int32, SymId]
    ## By the allocation of a constant: its symbol. Kept for one report, the search is slow.

  Spot = object
    ## A pointer inside of a block, as the types see it.
    path: string    ## `.onClick` or `.handlers[0]`
    first: SymId    ## the outermost field of the program on the way
    leaf: Cursor    ## the type of the pointer, a nil cursor if it is not known

proc noEnv(): Env = Env(typ: default(Cursor), start: 0, owner: "")

proc symOfConst(m: Machine; known: var EnvTypes; id: AllocId): SymId =
  if known.hasKey(int32(id)): return known.getOrDefault(int32(id), NoSymId)
  result = NoSymId
  let globals = m.globals
  for s, g in pairs(globals):
    if g.address.prov == id: result = s
  known[int32(id)] = result

proc envAt(m: Machine; known: var EnvTypes; id: AllocId; start: int): Env =
  result = noEnv()
  let vt = pointerAt(m.mem, id, start)
  var base, size = 0'u64
  if int(vt.prov) <= 0 or not isConst(m.mem, vt): return
  bounds m.mem, vt.prov, base, size
  if vt.address != base or not siteName(m.mem, siteOf(m.mem, vt.prov)).endsWith(VtEnd): return
  let vtSym = symOfConst(m, known, vt.prov)
  if vtSym == NoSymId: return
  let name = m.prog.pool.symString(vtSym)
  let at = name.rfind(VtEnd & ".")
  if at < 0: return
  let s = m.prog.pool.symId(name.substr(0, at + "`env".len - 1) & name.substr(at + VtEnd.len))
  if not hasDecl(m.prog, s): return
  let d = findDecl(m.prog, s)
  if d.stmtKind != TypeS: return
  let typ = asTypeDecl(d).name
  bounds m.mem, id, base, size
  if typeInfo(m.layout, typ).class == AggT and start + typeInfo(m.layout, typ).size == int(size):
    result = Env(typ: typ, start: start, owner: symName(m.prog, s).substr(0, at - 1))

proc envOf(m: Machine; known: var EnvTypes; id: AllocId): Env =
  ## One count is in front of the object, two with a cycle collector.
  result = envAt(m, known, id, 8)
  if cursorIsNil(result.typ): result = envAt(m, known, id, 16)

proc isEnvironment*(m: Machine; known: var EnvTypes; id: AllocId): bool =
  not cursorIsNil(envOf(m, known, id).typ)

proc isOfProgram(m: Machine; objType: Cursor): bool =
  ## The fields of the library and of types that the compiler makes are not what the program wrote.
  let body = resolve(m.layout, objType)
  result = not cursorIsNil(body) and libraryPart(posOf(m.prog, body).file) < 0
  if result and objType.kind in {Symbol, SymbolDef}:
    result = not m.prog.pool.symString(symId(objType, m.prog.pool)).startsWith("`")

proc fieldWith(m: Machine; objType: Cursor; offset: int; dest: var FieldInfo): bool =
  ## The one field that has this byte. A union has several.
  var found = 0
  for depth in 0 .. Levels:
    let t = baseType(m.layout, objType, depth)
    if cursorIsNil(t): break
    for f in objectFields(m.layout, t):
      let size = typeInfo(m.layout, f.typ).size
      if f.bitWidth == 0 and offset >= f.offset and offset < f.offset + size:
        dest = f
        inc found
  result = found == 1

proc shownName(m: Machine; field: SymId): string =
  let name = symName(m.prog, field)
  result = if name.endsWith(FieldEnd): name.substr(0, name.len - FieldEnd.len - 1) else: name

proc placeIn(m: Machine; typ: Cursor; offset: int; dest: var Spot): bool =
  ## Follows fields and elements down to the pointer at this offset of a value of the type.
  let t = typeInfo(m.layout, typ)
  case t.class
  of PtrT, ProcT:
    dest.leaf = typ
    result = offset == 0
  of AggT:
    var f = noField()
    result = fieldWith(m, typ, offset, f)
    if result:
      if isOfProgram(m, typ):
        if dest.first == NoSymId: dest.first = f.sym
        dest.path.add "." & shownName(m, f.sym)
      result = placeIn(m, f.typ, offset - f.offset, dest)
  of ArrayT:
    let size = typeInfo(m.layout, elemType(m.layout, typ)).size
    result = size > 0
    if result:
      dest.path.add "[" & $(offset div size) & "]"
      result = placeIn(m, elemType(m.layout, typ), offset mod size, dest)
  else: result = false

proc placeBehind(m: Machine; pointerType: Cursor; into: Pointer; offset: int; dest: var Spot): bool =
  ## The same for a block that a pointer of this type points into: to one value, or to the first of several.
  var base, size = 0'u64
  bounds m.mem, into.prov, base, size
  let elem = elemType(m.layout, pointerType)
  let t = resolve(m.layout, pointerType)
  if cursorIsNil(elem) or cursorIsNil(t) or into.address < base: return false
  let inside = offset - int(into.address - base)
  let one = typeInfo(m.layout, elem).size
  if inside < 0 or one <= 0: return false
  if t.typeKind == AptrT:
    dest.path.add "[" & $(inside div one) & "]"
    result = placeIn(m, elem, inside mod one, dest)
  else: result = inside < one and placeIn(m, elem, inside, dest)

proc noSpot(): Spot = Spot(path: "", first: NoSymId, leaf: default(Cursor))

proc closureAt(m: Machine; holder: AllocId; offset: int): int32 =
  ## A closure is the proc in the word before the pointer to its environment. -1 if there is no proc.
  let fn = pointerAt(m.mem, holder, offset - 8)
  result = if int(fn.prov) <= 0: -1'i32 else: m.procOfAlloc.getOrDefault(int32(fn.prov), -1'i32)

proc mentions(p: Program; n: Cursor; s: SymId): bool =
  result = false
  if n.kind == Symbol: result = symId(n, p.pool) == s
  elif n.kind == TagLit:
    var k = sub(n)
    while k.hasMore:
      if mentions(p, k, s): return true
      skip k

proc rank(m: Machine; holder: AllocId; offset: int; variable: SymId): int =
  ## 2 for a closure that uses the variable, 1 for another closure, 0 for none. Closures of one proc share their
  ## environment, so a closure also keeps the variables alive that only the others use.
  let id = closureAt(m, holder, offset)
  result = if id < 0'i32: 0 elif mentions(m.prog, m.procs[int(id)].decl, variable): 2 else: 1

proc firstStep(m: Machine; e: Env; id, target: AllocId; offset: var int): Spot =
  ## The field of an environment that refers to the block, without a type if none was found.
  result = noSpot()
  var best = -1
  for at in pointersTo(m.mem, id, target):
    var f = noField()
    if fieldWith(m, e.typ, at - e.start, f):
      var spot = Spot(path: "." & shownName(m, f.sym), first: f.sym, leaf: default(Cursor))
      if placeIn(m, f.typ, at - e.start - f.offset, spot) and rank(m, id, at, f.sym) > best:
        best = rank(m, id, at, f.sym)
        offset = at
        result = spot

proc isUpLink(m: Machine; known: var EnvTypes; way: seq[AllocId]; i: int): bool =
  ## The block is an environment and refers to the next one as that of the proc around its own.
  let e = envOf(m, known, way[i])
  let next = way[(i + 1) mod way.len]
  var offset = 0
  result = not cursorIsNil(e.typ) and isEnvironment(m, known, next) and
           shownName(m, firstStep(m, e, way[i], next, offset).first) == UpLink

proc setClosure(m: Machine; holder, env: AllocId; typed: int; path: string; variable: SymId; dest: var CaptureNote) =
  ## The closure in `holder` that keeps `env` alive: the one at the offset `typed` where the types led, else any.
  var offset = typed
  var best = if typed >= 0: rank(m, holder, typed, variable) else: 0
  if best == 0:
    for at in pointersTo(m.mem, holder, env):
      if rank(m, holder, at, variable) > best:
        best = rank(m, holder, at, variable)
        offset = at
  if best == 0: return
  let p = m.procs[int(closureAt(m, holder, offset))]
  dest.procName = p.name
  dest.pos = posOf(m.prog, p.decl)
  dest.holderBlock = blockNumber(m.mem, holder)
  dest.captures = best == 2
  if offset == typed: dest.holder = path

proc followWay(m: Machine; known: var EnvTypes; way: seq[AllocId]; start: Spot; startOffset: int;
               dest: var CaptureNote) =
  ## From the block that the variable refers to, to the first closure on the way.
  var spot = start
  var path = start.path.substr(1)
  var offset = startOffset           # of the pointer to `way[i]` in the block before, -1 when the types are lost
  for i in 1 .. min(way.len, Levels):
    let id = way[i mod way.len]
    if i == way.len or isEnvironment(m, known, id):
      setClosure m, way[i - 1], id, offset, path, start.first, dest
      dest.sameBlock = i == way.len
      return
    let into = if offset >= 0: pointerAt(m.mem, way[i - 1], offset) else: nilPointer()
    var best = -1
    var found = noSpot()
    offset = -1
    for at in pointersTo(m.mem, id, way[(i + 1) mod way.len]):
      var inner = noSpot()
      if into.prov == id and placeBehind(m, spot.leaf, into, at, inner) and rank(m, id, at, start.first) > best:
        best = rank(m, id, at, start.first)
        offset = at
        found = inner
    path.add found.path
    spot = found

proc captureNote*(m: Machine; known: var EnvTypes; cycle: seq[AllocId]): CaptureNote =
  ## `cycle` is a way around a lost cycle that starts with an environment, or it is empty.
  result = CaptureNote(heapBlock: 0, owner: "", variable: "", target: 0, holder: "", holderBlock: 0, procName: "",
                       pos: noPos(), captures: false, sameBlock: false)
  if cycle.len == 0: return
  var first = 0     # the environment of an inner proc says less than the one it refers to
  while first < cycle.len - 1 and isUpLink(m, known, cycle, first): inc first
  var way: seq[AllocId] = @[]
  for i in 0 ..< cycle.len: way.add cycle[(first + i) mod cycle.len]
  let e = envOf(m, known, way[0])
  if cursorIsNil(e.typ): return
  result.heapBlock = blockNumber(m.mem, way[0])
  result.owner = e.owner
  var offset = -1
  let start = firstStep(m, e, way[0], way[1 mod way.len], offset)
  if offset < 0 or shownName(m, start.first) == UpLink and isEnvironment(m, known, way[1 mod way.len]): return
  result.variable = shownName(m, start.first)
  result.target = blockNumber(m.mem, way[1 mod way.len])
  followWay m, known, way, start, offset, result
