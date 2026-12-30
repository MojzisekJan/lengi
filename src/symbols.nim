## What the names of a program stand for: the types of values, procs, globals and string literals. A proc or global gets
## its number and its place in memory when the code of another proc mentions it first.
##
## The allocator of the `system` module takes big pieces from `mmap`. Inside of such a piece no error would show, so its
## procs are replaced and every request becomes an allocation of its own. See `heapOpOf`.

import std / [tables, strutils, algorithm]
import "../compiler/src/lib" / nifcore
import platform, values, memory, modules, layout, code, cnames, cfiles, cextras

proc voidTy*(): Ty = Ty(kind: TVoid, size: 0'i64, align: 1'i32, cur: default(Cursor))
proc badTy*(): Ty = Ty(kind: TBad, size: 0'i64, align: 1'i32, cur: default(Cursor))

proc tyOf*(m: Machine; t: Cursor): Ty =
  if cursorIsNil(t): return badTy()
  if t.kind == DotToken: return voidTy()
  let i = typeInfo(m.layout, t)
  result = Ty(kind: TBad, size: int64(i.size), align: int32(i.align), cur: t)
  case i.class
  of IntT: result.kind = TInt
  of UIntT, CharT: result.kind = TUInt
  of TypeClass.BoolT: result.kind = TBool
  of FloatT: result.kind = if i.size <= 8: TFloat else: TBad
  of TypeClass.PtrT, ProcT: result.kind = TPtr
  of TypeClass.VoidT: result.kind = TVoid
  of AggT, TypeClass.ArrayT: result.kind = TAgg
  of FlexT: result.kind = TFlex
  of UnknownT: result.kind = TBad

proc plain*(k: TyKind; size: int): Ty = Ty(kind: k, size: int64(size), align: int32(size), cur: default(Cursor))

proc isEnv(m: Machine; name: Cursor): bool =
  name.kind in {Symbol, SymbolDef} and
    symName(m.prog, symId(name, m.prog.pool)) == EnvName

proc parseSig*(m: Machine; decl: Cursor): Sig =
  ## Of a proc or a proctype.
  result = Sig(params: @[], ret: voidTy(), varargs: false)
  var n = decl
  let t = takeProcType(n)
  if t.params.kind == TagLit:
    var p = sub(t.params)
    while p.hasMore:
      var one = p
      let d = takeParamDecl(one)
      if d.typ.typeKind == VarargsT: result.varargs = true
      else:
        result.params.add tyOf(m, d.typ)
        result.hasEnv = isEnv(m, d.name)
      skip p
  result.ret = tyOf(m, t.returnType)

proc sameClass(a, b: Ty): bool =
  ## Values of both types are passed in the same way.
  if a.kind == TAgg or b.kind == TAgg: a.kind == b.kind and a.size == b.size
  elif a.kind == TFloat or b.kind == TFloat: a.kind == b.kind and a.size == b.size
  else: a.size == b.size

proc describe(t: Ty): string =
  case t.kind
  of TVoid: result = "nothing"
  of TAgg: result = "an object of " & plural(int(t.size), "byte")
  of TFloat: result = "a float of " & plural(int(t.size), "byte")
  else: result = "a value of " & plural(int(t.size), "byte")

proc checkSignature*(want, have: Sig): string =
  result = ""
  if want.params.len != have.params.len:
    if not (have.hasEnv and want.params.len == have.params.len - 1):
      return "a proc with " & plural(have.params.len, "parameter") & " is called with " & $want.params.len
  for i in 0 ..< want.params.len:
    if not sameClass(want.params[i], have.params[i]):
      return "parameter " & $(i + 1) & " of the proc is " & describe(have.params[i]) &
        ", but the call passes " & describe(want.params[i])
  let aggregates = want.ret.kind == TAgg or have.ret.kind == TAgg
  if (want.ret.kind != TVoid or aggregates) and not sameClass(want.ret, have.ret):
    result = "the proc returns " & describe(have.ret) & ", but the call expects " & describe(want.ret)

proc isAllocator(file: string): bool =
  file.endsWith("/std/system/memory.nim") or file.endsWith("/std/system/mimalloc.nim") or
    file.endsWith("/std/system/alloc.nim")

proc heapOpOf(m: Machine; name: string; decl: Cursor; sig: Sig): int32 =
  ## The allocator procs that lengi replaces. The versions with a `MemRegion` have one parameter more.
  result = -1'i32
  case name
  of "rawAlloc", "alloc", "allocFixed": result = int32(ord(HeapAlloc))
  of "alloc0": result = int32(ord(HeapAlloc0))
  of "realloc": result = int32(ord(HeapRealloc))
  of "rawDealloc", "dealloc", "deallocFixed": result = int32(ord(HeapFree))
  of "allocatedSize", "ptrSize": result = int32(ord(HeapSize))
  else: discard
  if name == "realloc" and not posOf(m.prog, decl).file.endsWith("/std/system/mimalloc.nim"):
    result = int32(ord(HeapReallocOrFree))
  if name == "rawAlloc" and sig.params.len > 2: result = -1'i32      # with an alignment behind the size
  if result >= 0'i32 and (sig.params.len == 0 or not isAllocator(posOf(m.prog, decl).file)): result = -1'i32

proc regionOpOf(name: string): int32 =
  ## The other procs of `memory.nim` and those of `alloc.nim` that they call: threads and numbers for statistics.
  case name
  of "acquireMemRegion", "releaseMemRegion", "drainForeignFrees", "regionSafepoint", "regionOffline", "regionOnline",
     "regionParticipate", "nimAllocThreadInit", "nimAllocThreadTeardown", "heapSafepoint", "heapOffline", "heapOnline",
     "heapParticipate": int32(ord(HeapNothing))
  of "getOccupiedMem", "getTotalMem", "sumRegionOccupied", "collectedOccupiedMem": int32(ord(HeapInUse))
  of "getFreeMem", "releaseFreePages", "requestCollect", "requestHeapCollect", "releasedMem": int32(ord(HeapZero))
  of "collectStep", "heapCollectDone": int32(ord(HeapDone))
  else: -1'i32

proc takeFrameProc(m: Machine; p: Proc) =
  ## `deallocFrame` of `system.nim`. With the default allocator its body contains the code of `dealloc`.
  if p.name != "deallocFrame" or p.sig.params.len != 1: return
  for f in objectFields(m.layout, elemType(m.layout, p.sig.params[0].cur)):
    if symName(m.prog, f.sym) == "callee":
      p.kind = HeapProc
      p.fn = int32(ord(HeapFreeFrame))
      p.calleeAt = int32(f.offset)

proc libraryName(cname: string; sig: Sig): string =
  ## The function behind a macro of the C library that looks at the type of its argument.
  result = cname
  if cname == "fpclassify" and sig.params.len == 1:
    result = if sig.params[0].size == 4: "__fpclassifyf" else: "__fpclassify"

proc newProc*(s: SymId; name: string; decl: Cursor; sig: Sig): Proc =
  Proc(sym: s, name: name, kind: LengProc, fn: -1'i32, sig: sig, decl: decl, address: nilPointer())

proc definition*(m: Machine; s: SymId): SymId =
  ## The symbol behind an `importc` that another module of the program exports, else `s`.
  result = s
  let cname = importName(m.prog, s)
  if cname.len > 0:
    var e = findExport(m.prog, cname)
    if e == NoSymId and cname in ExtraVariables: e = ownFunction(m.prog, cname)
    if e != NoSymId and importName(m.prog, e).len == 0: result = e

proc procId*(m: Machine; s: SymId): int32 =
  ## The number of a declared proc. Its body is prepared at the first call.
  result = m.procIds.getOrDefault(s, -1'i32)
  if result >= 0'i32: return
  let d = definition(m, s)
  if d != s:
    result = procId(m, d)
    m.procIds[s] = result
    return
  let decl = findDecl(m.prog, s)
  let sig = parseSig(m, decl)
  let p = newProc(s, symName(m.prog, s), decl, sig)
  let cname = importName(m.prog, s)
  if cname.len > 0:
    p.name = cname
    p.kind = ExternProc
    p.fn = externId(libraryName(cname, sig))
    let header = findPragma(pragmasOf(decl), HeaderP)
    if p.fn < 0'i32 and not cursorIsNil(header):
      let inlined = headerFunction(m.prog, cname, strVal(sub(header), m.prog.pool))
      if inlined != NoSymId:
        result = procId(m, inlined)
        m.procIds[s] = result
        return
    if p.fn < 0'i32:
      let own = ownFunction(m.prog, cname)
      if own != NoSymId:
        result = procId(m, own)
        m.procIds[s] = result
        return
  else:
    p.fn = heapOpOf(m, p.name, decl, sig)
    let file = posOf(m.prog, decl).file
    let isInner = file.endsWith("/std/system/alloc.nim")
    if p.fn < 0'i32 and (isInner or file.endsWith("/std/system/memory.nim")): p.fn = regionOpOf(p.name)
    if p.fn >= 0'i32: p.kind = HeapProc
    elif isInner: p.kind = InnerHeapProc
    elif file.endsWith("/std/system.nim"): takeFrameProc m, p
  result = int32(m.procs.len)
  m.procs.add p
  m.procIds[s] = result

proc procAddress*(m: Machine; id: int32): Pointer =
  let p = m.procs[id]
  if p.address.prov == NoAlloc:
    p.address = allocate(m.mem, 1, 16, ProcAddr, newSite(m.mem, p.name, posOf(m.prog, p.decl)))
    m.procOfAlloc[int32(p.address.prov)] = id
  result = p.address

proc addressByName*(m: Machine; name: string): Pointer =
  ## For `dlsym`: the address of a C function that lengi has, or nil.
  result = nilPointer()
  for id in 0 ..< m.procs.len:
    if m.procs[id].kind == ExternProc and m.procs[id].name == name: return procAddress(m, int32(id))
  let fn = externId(name)
  if fn < 0'i32: return
  let p = newProc(NoSymId, name, default(Cursor), Sig(params: @[], ret: voidTy(), varargs: false))
  p.kind = ExternProc
  p.fn = fn
  p.anySig = true
  p.address = allocate(m.mem, 1, 16, ProcAddr, newSite(m.mem, name, noPos()))
  m.procOfAlloc[int32(p.address.prov)] = int32(m.procs.len)
  result = p.address
  m.procs.add p

proc stringAddress*(m: Machine; s: string): Pointer =
  ## A C string literal. Equal ones share their memory.
  result = m.strings.getOrDefault(s, nilPointer())
  if result.prov == NoAlloc:
    result = allocate(m.mem, s.len + 1, 1, ConstData, newSite(m.mem, "string literal", noPos()))
    for i in 0 .. s.len:
      let ch = if i < s.len: ord(s[i]) else: 0
      discard storeScalar(m.mem, result + i, 1, 1, number(ch))
    freeze(m.mem, result)
    m.strings[s] = result

proc newValid(enumType: Cursor; name: string): ValidValues =
  ## 0 is allowed for every enum, because `alloc0` and `default` set it. The compiler's own tests print such a value.
  result = ValidValues(lo: 0'i64, hi: 0'i64, list: @[0'i64], start: 0'i32, name: name)
  var f = sub(enumType)
  skip f
  while f.hasMore:
    if f.substructureKind == EfldU:
      let x = enumValue(f)
      result.lo = min(result.lo, x)
      result.hi = max(result.hi, x)
      if x != 0'i64: result.list.add x
    skip f
  sort result.list
  if result.lo == 0'i64:
    for x in result.list:
      if x == int64(result.start) and x < 0x7fff'i64: inc result.start
  if result.hi - result.lo == int64(result.list.len) - 1'i64: result.list = @[]

proc validIndex*(m: Machine; ty: Ty): int32 =
  ## Index in `m.valid`, -1 if every value of the type is allowed. An enum of C may have more values than declared.
  if ty.kind == TBool: return 0'i32
  result = -1'i32
  if ty.kind notin {TInt, TUInt} or cursorIsNil(ty.cur): return
  let body = resolve(m.layout, ty.cur)
  if cursorIsNil(body) or body.kind != TagLit or body.typeKind != EnumT: return
  let id = body.toUniqueId
  if m.validOf.hasKey(id): return m.validOf.getOrDefault(id)
  var name = "the enum"
  if ty.cur.kind == Symbol:
    let s = symId(ty.cur, m.prog.pool)
    name = m.prog.pool.symString(s)
    name = name.substr(0, name.find('.') - 1)
    if importName(m.prog, s).len > 0: name = ""
  if name.len > 0:
    if m.valid.len < 0x10000:
      result = int32(m.valid.len)
      m.valid.add newValid(body, name)
  m.validOf[id] = result

proc isTracked*(m: Machine; name: string; decl: Cursor): bool =
  ## A variable for `--track`. Those of the library with the same name do not count.
  m.trackName.len > 0 and name == m.trackName and libraryPart(posOf(m.prog, decl).file) < 0

proc newGlobal*(m: Machine; s: SymId): GlobalVar =
  ## New memory for a global, a constant or the thread variable of one thread, without its initial value.
  result = GlobalVar(address: nilPointer(), ty: badTy())
  let node = findDecl(m.prog, s)
  var n = node
  let d = takeVarDecl(n)
  let t = varType(m.layout, node, initTable[SymId, Cursor]())
  result.ty = tyOf(m, t)
  if result.ty.kind == TBad: return
  let size = storageSize(m.layout, t, d.value)
  let isConst = node.stmtKind == ConstS
  let own = symName(m.prog, s)
  # the compiler's name for the constant that holds a long string literal
  let name = if isConst and own == "strlit": "string literal with header" else: own
  var pos = posOf(m.prog, node)
  if isMadeByNim(pos.file): pos = noPos()      # Nim 2 writes no line of the source for the declaration of a global
  result.address = allocateVariable(m.mem, size, declAlign(m.layout, d.pragmas, t), (if isConst: ConstData else: Global),
                                    newSite(m.mem, name, pos))
  if size > 0: discard fillBytes(m.mem, result.address, size, 0'u8)
  if not isConst and isTracked(m, name, node): track m.mem, result.address

proc streamIndex*(name: string): int =
  ## Of a C variable, -1 for any other. The second names are those of macOS.
  case name
  of "stdin", "__stdinp": 0
  of "stdout", "__stdoutp": 1
  of "stderr", "__stderrp": 2
  else: -1

proc streamVariable*(m: Machine; index: int): Pointer =
  ## The variable `stdin`, `stdout` or `stderr`. `stdio.nim` knows the block that it points to.
  if m.streamVars[index].prov == NoAlloc:
    let site = newSite(m.mem, ["stdin", "stdout", "stderr"][index], noPos())
    m.streams[index] = allocate(m.mem, FileSize, 8, Global, site)
    discard fillBytes(m.mem, m.streams[index], FileSize, 0'u8)
    m.streamVars[index] = allocate(m.mem, 8, 8, Global, site)
    discard storeScalar(m.mem, m.streamVars[index], 8, 8, toScalar(m.streams[index]))
  result = m.streamVars[index]

proc threadVarIndex*(m: Machine; s: SymId): int =
  for i in 0 ..< m.threadVars.len:
    if m.threadVars[i] == s: return i
  result = m.threadVars.len
  m.threadVars.add s

proc cConstant*(name: string): int64 =
  ## The value of an imported C macro, -1 when it is not known.
  case name
  of "__ATOMIC_RELAXED": result = 0'i64
  of "__ATOMIC_CONSUME": result = 1'i64
  of "__ATOMIC_ACQUIRE": result = 2'i64
  of "__ATOMIC_RELEASE": result = 3'i64
  of "__ATOMIC_ACQ_REL": result = 4'i64
  of "__ATOMIC_SEQ_CST": result = 5'i64
  of "FP_NAN": result = int64(FpNan)
  of "FP_INFINITE": result = int64(FpInfinite)
  of "FP_ZERO": result = int64(FpZero)
  of "FP_SUBNORMAL": result = int64(FpSubnormal)
  of "FP_NORMAL": result = int64(FpNormal)
  else: result = -1'i64

proc isKnownConstant*(name: string): bool {.nimcall.} =
  name == "environ" or name in ExtraVariables or streamIndex(name) >= 0 or cConstant(name) >= 0'i64
