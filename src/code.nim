## The prepared form of a proc: a flat list of instructions on registers. Made once by `lower.nim`, run by `eval.nim`.
##
## A register holds one scalar in canonical form: integers are extended to 64 bits as their C type says, bools are
## 0 or 1, floats are their IEEE bits. Aggregates and variables with a taken address live in the simulated memory, their
## registers hold the address.

import std / [tables, sets, algorithm]
import values, memory, modules, layout, hooks, laws, faults, contracts

type
  TyKind* = enum
    TVoid, TInt, TUInt, TBool, TPtr, TFloat, TAgg, TFlex, TBad

  Ty* = object
    ## `kind` and `size` decide how a value is computed, `cur` is the Leng type for fields and elements.
    kind*: TyKind
    align*: int32
    size*: int64
    cur*: Cursor

  Op* = enum
    OpNop,
    OpConst,        ## a = imm
    OpAddrConst,    ## a = consts[imm]
    OpLock          ## the library lock at address b: imm is a `LockEvent`, a the register of the result
    OpThreadVar     ## a = address of the thread variable imm of the running thread
    OpUninit,       ## a = uninitialised, imm is the `prov` that names the variable
    OpMov,          ## a = b
    OpSext8, OpSext16, OpSext32, OpZext8, OpZext16, OpZext32, OpToBool,   ## a = conv b
    OpAdd, OpSub, OpMul, OpAnd, OpOr, OpXor, OpShl, OpShrS, OpShrU, OpDivS, OpDivU, OpModS, OpModU,  ## a = b op c
                    ## OpDivS and OpModS of C code have the size in x: the smallest integer by -1 is an error there
    OpAddI, OpSubI, OpMulI, OpAndI, OpOrI, OpXorI, OpShlI, OpShrSI, OpShrUI, OpDivSI, OpDivUI, OpModSI, OpModUI,
    OpNot, OpNeg, OpNotBool,
    OpSetEq, OpSetNe, OpSetLtS, OpSetLeS, OpSetLtU, OpSetLeU,   ## a = b op c
    OpFloat,        ## a = b FloatOp(k) c, width in x
    OpFloatConv,    ## a = conv b, FloatConv in k
    OpJmp,          ## goto a. The first of the jumps, see `isJump`
    OpJmpOut,       ## release the slots b ..< c, goto a
    OpJTrue, OpJFalse,  ## if b: goto a
    OpJEq, OpJNe, OpJLtS, OpJLeS, OpJLtU, OpJLeU,               ## if b op c: goto a
    OpJEqI, OpJNeI, OpJLtSI, OpJLeSI, OpJGtSI, OpJGeSI, OpJLtUI, OpJLeUI, OpJGtUI, OpJGeUI,  ## if b op imm: goto a
    OpSwitch,       ## goto tables[c][b - imm], or on when it is outside
    OpLoad8,        ## a = 8 bytes at b + imm
    OpLoadU, OpLoadS,   ## a = k bytes at b + imm, alignment x. OpLoadS extends the sign of 1, 2 or 4 bytes
    OpLoadValid,    ## the same for a bool or an enum, c is made by `validOperand`
    OpStore,        ## k bytes at a + imm = b, alignment x
    OpLoadBits,     ## a = bit field at b + imm, bits k to k + x, see `bitOperand` for c
    OpStoreBits,    ## bit field at a + imm = b, see `bitOperand` for c
    OpStoreI,       ## k bytes at a + imm = the number b, alignment x
    OpLea,          ## a = b + imm
    OpIndex,        ## a = b + c * imm
    OpBound,        ## b must be in 0 .. imm, or 0 ..< imm when k is 0
    OpAlloc,        ## slot a = new variable vars[imm]
    OpAllocBytes,   ## slot a = new variable vars[imm] of b bytes, an array of variable length in C
    OpTrack,        ## the variable at address a is the one of `--track`. It is a parameter if k is 1
    OpTemp,         ## the same for a temporary, kept if it exists
    OpRelease,      ## release the slots b ..< c
    OpCopy,         ## imm bytes from b, aligned to k, to a, aligned to x
    OpZero,         ## imm bytes at a
    OpOvf,          ## a = b op c with overflow flag in register imm; OvfOp in k, type size in x (negative: unsigned)
    OpCall,         ## procs[a], imm arguments from register b, result to c
    OpCallReady,    ## the same for a proc whose code is made, its ProcPtr is imm
    OpCallPtr,      ## proc pointer in a, x arguments from b, result to c, signature sigs[imm]
    OpExtern,       ## C function a, arguments from b, result to c, imm arguments
    OpIntrinsic,    ## IntrinsicOp a, arguments from b, result to c, size in x, count in imm
    OpRet,          ## return b, or nothing when b is negative
    OpRetAgg,       ## copy imm bytes from b, aligned to k, to the result
    OpNoReturn,     ## the end of a proc that must return a value, or messages[imm - 1]
    OpStop,         ## the end of an initialiser
    OpFuse,         ## a = b * c + register imm with one rounding, width in x. The product is negated for 1 in k,
                    ## the other operand for 2
    OpChunkSize     ## a = the `size` the allocator would keep for the heap block at b, see `chunkSize` in lower.nim
    OpTraced        ## the jump, `case` or comparison in k, or two strings at b and c for OpNop. Noted for `lengi fuzz`
    OpTestHooks     ## the proc is the `=destroy` of hookChecks.types[imm]
    OpSeen          ## the statement seen[imm] runs, for `--coverage`
    OpTestLaws      ## the proc has to keep laws, it is laws.procs[imm]
    OpCompared      ## the parameters are the result of a proc and the wrong one that takes its place
    OpBroken        ## a contract is false, `contracts.nim` has it by the symbol of the proc
    OpLend          ## the parameter a gets a loan of imm bytes, `LoanKind` in k, `Site` in c. It ends with slot b
    OpLenStored     ## the length of a `seq` was stored at a + imm, its items have c bytes. With 1 in k: that of a long
                    ## `string`, whose characters begin c bytes behind it. The library always reads x of them
    OpArray         ## a = b + imm with the bounds of the array arrays[c], for `--array-bounds`
    OpObject        ## a = b, which was cast to a pointer to an object of imm bytes, for `--array-bounds`
    OpCount         ## for `--costs`, at the start of a proc: its call begins, or it changes the count of the `ref`
                    ## object at b. imm is a `CountOp`
    OpUnsupported   ## messages[imm]

  FloatOp* = enum
    FAdd, FSub, FMul, FDiv, FNeg, FEq, FNe, FLt, FLe

  FloatConv* = enum
    IntToF64, UIntToF64, IntToF32, UIntToF32, F32ToF64, F64ToF32, FloatToInt
    ## FloatToInt: from the size in x, to the size in imm (negative: unsigned)

  OvfOp* = enum
    OvfAdd, OvfSub, OvfMul, OvfDiv, OvfMod

  Instr* = object
    op*: Op
    k*: uint8
    x*: int16
    a*, b*, c*: int32
    imm*: int64

  Code* = unchecked ptr UncheckedArray[Instr]
  Regs* = unchecked ptr UncheckedArray[Scalar]

  ValidValues* = object
    ## Of a bool or an enum, as registers hold them.
    lo*, hi*: int64
    list*: seq[int64]   ## all of them in ascending order when there are holes, else empty
    start*: int32       ## the values from 0 up to this one are allowed, at most 0x7fff
    name*: string

  VarInfo* = object
    site*: Site
    align*: int32
    size*: int64

  ArrayField* = object
    ## The memory that a pointer to an array in an object may use. With a union that is all of the union.
    before*: int64       ## bytes in front of the array
    size*, rest*: int64  ## see `Part` in parts.nim
    isLast*: bool        ## nothing of a larger object follows it
    site*: Site

  Sig* = object
    params*: seq[Ty]
    ret*: Ty
    varargs*: bool
    hasEnv*: bool      ## the last parameter is the environment of a closure in Nim 2. If it is nil, Nim calls the proc without it.
    accepted*: int32   ## in `sigs`: the proc that the last call went to, plus 1, or 0

  AggParam* = object
    reg*, align*: int32
    size*: int64        ## `VariableArguments` for all arguments behind the last parameter
    site*: Site

  Position* = object
    ## Code of templates and inline procs keeps the position in the library. `user` is the closest node around it that
    ## is not from the library.
    node*, user*: Cursor
    pos*, userPos*: SrcPos      ## filled in when they are needed

  Spot* = object
    ## What every heap call and the end of a variable need of a `Position`. Apart from it, because only a report reads
    ## the rest, and that is eight times as large.
    site*: Site                 ## of `userPos`, for `allocate` and `release`
    inlined*: int32             ## the call that was replaced by this code, index in `inlinedCalls`, or -1
    known*: bool
    userInLib*: bool

  InlinedCall* = object
    call*: Cursor
    place*: Cursor              ## the node of the replaced call, which may be in the library
    outer*: int32               ## the call that this one was inlined with, or -1
    site*: Site                 ## of the call, `NoSite` in the library or before it is `known`
    known*: bool

  Touch* = object
    ## Bytes that a C function has read or written, for the race check.
    place*: Pointer
    size*: int
    write*: bool

  ProcKind* = enum
    LengProc, ExternProc, HeapProc,
    InnerHeapProc      ## of the default allocator, called only by its other procs, which lengi replaces

  ProcObj* = object
    ## What a call and a return read comes first, so that it is in one or two lines of the CPU cache.
    code*: seq[Instr]
    aggParams*: seq[AggParam]    ## the proc gets its own copy
    borrowed*: seq[AggParam]     ## read in the memory of the caller
    slotLo*, slotHi*: int32  ## registers of variables in memory
    tempLo*, tempHi*: int32
    nregs*: int32
    clearLo*, clearHi*: int32  ## the registers that lose their old value when the proc is called
    kind*: ProcKind
    ready*: bool       ## `code` is made
    anySig*: bool            ## from `dlsym`, the first call through a pointer decides about `sig`
    noAlloc*: bool     ## has the pragma of this name
    lines*: seq[int32]       ## per instruction, index in `positions`
    calleeAt*: int32         ## for `HeapFreeFrame` the offset of the field
    spots*: seq[Spot]        ## of `positions`
    positions*: seq[Position]
    inlinedCalls*: seq[InlinedCall]
    sym*: SymId
    fn*: int32         ## the C function or HeapOp
    name*: string
    sig*: Sig
    decl*: Cursor
    address*: Pointer        ## when the address of the proc was taken
  Proc* = ref ProcObj
  ProcPtr* = ptr ProcObj     ## of a proc in `procs`, without reference counting

  CountOp* = enum
    CallBegins, CountUp, CountDown, CountDownOwned, CountUnknown,
    ProcBegins, ProcEnds       ## for `countsCalls`

  HeapOp* = enum
    HeapAlloc, HeapAlloc0, HeapRealloc, HeapFree, HeapSize,
    HeapReallocOrFree    ## 0 bytes give nil, as in the default allocator
    HeapFreeFrame        ## of a coroutine, only if its field `callee` is not nil
    HeapNothing, HeapInUse, HeapZero, HeapDone     # they return nothing, the bytes in use, 0 and true

  GlobalVar* = object
    address*: Pointer
    ty*: Ty

  LockEvent* = enum
    LockWanted, LockTried, LockGiven, LockGone

  SeenStatement* = object
    node*: Cursor
    ran*: bool

  MachineObj = object
    prog*: Program
    layout*: Layout
    mem*: Memory
    heapRoom*: int           ## bytes that the program may still allocate, -1 without a limit
    heapRefused*: bool         ## the program wanted more
    faults*: Faults            ## calls that fail on purpose
    procs*: seq[Proc]
    procIds*: Table[SymId, int32]
    noAllocs*: HashSet[string]   ## symbols of the procs with the pragma `noAlloc` that have not run yet
    noAllocRuns*: int        ## how many of them have run, so heap calls are checked
    procOfAlloc*: Table[int32, int32]
    globals*: Table[SymId, GlobalVar]
    globalIds*: seq[Pointer]    ## the memory of all globals
    environ*: Pointer          ## the C variable of this name
    traced*: bool              ## branches and comparisons are noted, see `OpTraced`
    clearsAll*: bool           ## no register keeps the value of an earlier call, see `allRoots` in eval.nim
    countsRefs*: bool          ## for `--costs`: procs begin with `OpCount`
    countsCalls*: bool         ## for `--budget` and `--growth`: procs begin and end with `OpCount`
    hooks*: HookMap            ## for `--costs`
    hookChecks*: HookChecks    ## for `--hooks`
    notesLines*: bool          ## for `--coverage`: statements begin with `OpSeen`
    seen*: seq[SeenStatement]
    laws*: LawChecks           ## for `--laws`
    contracts*: Contracts      ## for `--contracts`
    varParams*: HashSet[string]    ## for `--exclusive`, see varparams.nim
    streams*: array[3, Pointer]    ## the `FILE` of stdin, stdout and stderr, made for a C file that mentions them
    streamVars*: array[3, Pointer]
    notesTouches*: bool        ## fill `touches`
    touches*: seq[Touch]
    trackName*: string         ## of the variables for `--track`, or ""
    threadVars*: seq[SymId]
    strings*: Table[string, Pointer]
    consts*: seq[Pointer]
    vars*: seq[VarInfo]
    arrays*: seq[ArrayField]
    sigs*: seq[Sig]
    tables*: seq[seq[int32]]
    valid*: seq[ValidValues]       ## bool is the first
    validOf*: Table[int, int32]    ## index in `valid` by `toUniqueId` of the enum
    messages*: seq[string]
    pending*: seq[Proc]      ## initialisers to run before the next instruction
    errv*: Pointer
    fromLib*: seq[int8]      ## by FileId: 0 not known, 1 a file of the standard library, 2 another one
  Machine* = ref MachineObj

const VariableArguments* = -1'i64

proc isJump*(op: Op): bool {.inline.} =
  ## Its target is in `a`.
  op >= OpJmp and op <= OpJGeUI

proc isCondJump*(op: Op): bool {.inline.} = isJump(op) and op notin {OpJmp, OpJmpOut}

proc withNumber*(op: Op): Op =
  ## The operation whose second operand is `imm` instead of a register.
  case op
  of OpAdd: OpAddI
  of OpSub: OpSubI
  of OpMul: OpMulI
  of OpAnd: OpAndI
  of OpOr: OpOrI
  of OpXor: OpXorI
  of OpShl: OpShlI
  of OpShrS: OpShrSI
  of OpShrU: OpShrUI
  of OpDivS: OpDivSI
  of OpDivU: OpDivUI
  of OpModS: OpModSI
  of OpModU: OpModUI
  else: OpUnsupported

proc isScalar*(t: Ty): bool {.inline.} = t.kind in {TInt, TUInt, TBool, TPtr, TFloat}

proc contains*(v: ValidValues; x: int64): bool =
  if x < v.lo or x > v.hi: return false
  if v.list.len == 0: return true
  let i = lowerBound(v.list, x)
  result = i < v.list.len and v.list[i] == x

proc validOperand*(m: MachineObj; index: int): int32 =
  ## For OpLoadValid: the index in `valid`, and above it the first value to look up, 0 unless all below are allowed.
  let v = addr m.valid[index]
  result = (v.start shl 16'i32) or int32(index)

proc bitOperand*(signed: bool; align, skew: int32): int32 =
  ## For the instructions of bit fields: `skew` bytes before the address is a multiple of `align`, at most 8.
  int32(ord(signed)) or (align shl 8'i32) or (skew shl 16'i32)

proc instr*(op: Op; a, b, c: int32; imm: int64 = 0'i64; k = 0'u8; x = 0'i16): Instr =
  Instr(op: op, k: k, x: x, a: a, b: b, c: c, imm: imm)

proc newMachine*(prog: Program; seed: int): Machine =
  Machine(prog: prog, layout: initLayout(prog), mem: initMemory(seed), heapRoom: -1, heapRefused: false,
          faults: noFaults(), procs: @[],
          procIds: initTable[SymId, int32](), globalIds: @[], environ: nilPointer(), traced: false,
          clearsAll: false, countsRefs: false, countsCalls: false, hooks: initHookMap(), hookChecks: initHookChecks(), notesLines: false, seen: @[],
          laws: initLawChecks(), contracts: initContracts(),
          varParams: initHashSet[string](),
          streams: [nilPointer(), nilPointer(), nilPointer()], streamVars: [nilPointer(), nilPointer(), nilPointer()],
          notesTouches: false, touches: @[], trackName: "",
          procOfAlloc: initTable[int32, int32](),
          globals: initTable[SymId, GlobalVar](), threadVars: @[], strings: initTable[string, Pointer](),
          consts: @[], vars: @[], arrays: @[], sigs: @[], tables: @[],
          valid: @[ValidValues(lo: 0'i64, hi: 1'i64, list: @[], start: 2'i32, name: "bool")], validOf: initTable[int, int32](),
          messages: @[], pending: @[], errv: nilPointer(), fromLib: @[], noAllocs: initHashSet[string](),
          noAllocRuns: 0)
