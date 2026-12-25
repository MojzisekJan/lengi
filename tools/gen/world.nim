## State of the generator: random numbers, types, variables in scope and the output.
##
## A program has to be valid and its output fixed, or a difference between two runs would mean nothing:
## - Expressions have no side effects except for the hooks of `H0`, because the order of evaluation is not defined.
## - Loops have a fixed number of rounds and `cost` counts the work, so a program ends in well under a second.
## - Every variable has a state, `Frozen`: what a loop, a guard like `if s.len > 2` or a pointer forbids.
## - A call that changes something gets no other argument that reaches the same storage. Behind a `ref` only scalars are
##   passed to `var` parameters.
## - `next` of a `ref` object is set only when the object is made, so there are no cycles. Every object with a hook has
##   to be destroyed at the end, which the program checks by counting them in `live`.
## - Constants are wrapped in `same(...)` where the compiler would reject an overflow at compile time.
import std / strutils

type
  Rng* = object
    state: uint64

  TyKind* = enum
    IntT, FloatT, BoolT, EnumT, StrT, SetT, ArrT, SeqT, ObjT, CaseT, TupT, TabT, RefT, DistT, OwnT, HookT

  Field* = object
    name*: string
    ty*: int
    branch*: int            ## of a `CaseT`: the enum value it belongs to, -1 for a common field, see variants.nim

  Ty* = object
    kind*: TyKind
    name*: string           ## how the program spells it
    bits*: int
    signed*: bool
    el*: int                ## element of an array, seq or table, the enum of a set or a variant, base of a distinct
    n*: int                 ## length of an array, number of enum values, levels of types derived from a ref object
    inner*: int             ## the branch of a variant with a second `case`, or -1
    generic*: int           ## the generic object it is an instance of, or -1
    decl*: string           ## what stands in front of its `ck`, for instances
    fields*: seq[Field]

  Frozen* = enum
    Free                    ## anything goes
    NoReplace               ## the whole variable may not be replaced or get shorter
    NoResize                ## nor may it grow, somebody has the address of an element
    ReadOnly                ## a loop runs over it

  Var* = object
    text*: string           ## the name, or `p[]` for a pointer
    ty*: int
    mutable*: bool
    frozen*: Frozen
    atLeast*: int           ## elements that a seq surely has
    branch*: int            ## the known branch of a variant, -1 if unknown
    root*: int              ## the variable whose storage it is, mostly itself; for a pointer the one it points into
    owner*: int             ## the variable that must not be passed to the same call, for example the seq of an element
    whole*: bool            ## false for a pointer to a part of `root`
    derefs*: int
    global*: bool
    capturable*: bool       ## a closure can use it

  Loc* = object
    text*: string
    ty*: int
    root*: int              ## index in `vars`
    whole*: bool            ## the variable itself
    derefs*: int            ## how many `ref` are on the way
    viaElem*: bool          ## an element of a seq
    viaBranch*: bool
    mutable*: bool
    base*: string           ## for a field with access procs: the object
    field*: string          ## and the name of the procs without `see` and `edit`

  IterKind* = enum NoIter, InlineIter, ClosureIter

  ParamMode* = enum ByValue, ByVar, BySink

  Param* = object
    name*: string
    ty*: int
    mode*: ParamMode

  Routine* = object
    name*: string
    params*: seq[Param]
    ret*: int               ## -1 for none
    pure*, raising*, globals*, recursive*: bool
    expands*: bool          ## a template
    passive*: bool          ## runs in steps, but a call looks like any other
    iter*: IterKind
    rounds*: int            ## how often an iterator yields, roughly
    yieldCount*: int        ## number of `yield` in its code after inlining
    cost*: int

  Closure* = object
    name*: string
    ret*: int
    captures*: seq[int]     ## indices of variables
    globals*: bool
    cost*: int

  Gen* = ref object
    r*: Rng
    types*: seq[Ty]
    vars*: seq[Var]
    routines*: seq[Routine]
    closures*: seq[Closure]
    outp*: string
    indent*: int
    names*: int             ## counter for fresh names
    size*: int
    cost*, times*: int      ## estimated work so far, and how often the current place runs
    ret*: int
    pure*, canRaise*, canReturn*, inLoop*: bool
    usesGlobals*: bool
    depth*: int
    yields*: int            ## the type that an iterator yields here, -1 outside of iterators
    rounds*: int
    copies*: int            ## how often the current statement is in the program after inlining
    yieldCount*: int
    kernels*: int           ## number of loops made by kernels.nim
    iter*: IterKind
    passive*: bool
    without*: seq[string]
    avoid*: seq[int]        ## owners that may not be mentioned at the moment
    avoidRefs*: bool        ## nothing behind a `ref` may be mentioned
    sinking*: bool          ## nothing that a loop has borrowed may be mentioned

const
  MaxCopies* = 12           ## an inline iterator puts the loop body at each of its yields
  MaxCost* = 6000
  NoType* = -1

func next*(r: var Rng): uint64 =
  r.state = r.state + 0x9e3779b97f4a7c15'u64
  var z = r.state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)

func initRng*(seed: uint64): Rng = Rng(state: seed * 0x2545f4914f6cdd1d'u64 + 1'u64)

proc rnd*(g: Gen; n: int): int = int(next(g.r) mod uint64(max(n, 1)))
proc chance*(g: Gen; percent: int): bool = g.rnd(100) < percent
proc has*(g: Gen; feature: string): bool =
  result = true
  for i in 0 ..< g.without.len:
    if g.without[i] == feature: result = false

proc framed*(g: Gen): bool = g.iter != NoIter or g.passive
  ## May the locals of this code end up in the frame of a coroutine? For the code of an inline iterator that depends on
  ## who uses it.

proc emit*(g: Gen; line: string) =
  for i in 0 ..< g.indent: g.outp.add "  "
  g.outp.add line
  g.outp.add '\n'

proc fresh*(g: Gen; prefix: string): string =
  inc g.names
  result = prefix & $g.names

proc kind*(g: Gen; t: int): TyKind = g.types[t].kind
proc spell*(g: Gen; t: int): string = g.types[t].name

proc isScalar*(g: Gen; t: int): bool = g.kind(t) <= EnumT or g.kind(t) == SetT

proc hasDefault*(g: Gen; t: int): bool =
  let ty = g.types[t]
  case ty.kind
  of RefT: result = false
  of ArrT, DistT: result = g.hasDefault(ty.el)
  of ObjT, TupT, CaseT:
    result = true
    for i in 0 ..< ty.fields.len:
      if not g.hasDefault(ty.fields[i].ty): result = false
  else: result = true

proc addVar*(g: Gen; text: string; ty: int; mutable: bool): int {.discardable.} =
  result = g.vars.len
  g.vars.add Var(text: text, ty: ty, mutable: mutable, frozen: Free, atLeast: 0, branch: -1, root: result,
                 owner: result, whole: true, derefs: 0, global: false, capturable: false)

proc weight*(g: Gen; t: int): int =
  ## A rough count of the scalars inside, to keep containers of containers small.
  let ty = g.types[t]
  case ty.kind
  of ArrT: result = ty.n * g.weight(ty.el)
  of SeqT, TabT: result = 6 * g.weight(ty.el)
  of DistT, OwnT: result = 1 + g.weight(ty.el)
  of ObjT, TupT, CaseT, RefT:
    result = 1
    for i in 0 ..< ty.fields.len: result = result + g.weight(ty.fields[i].ty)
  else: result = 1

proc maxLen*(g: Gen; t: int): int =
  if g.weight(g.types[t].el) < 4: 24 else: 7

proc letter*(first: char; i: int): char = cast[char](uint8(ord(first) + i))
