## The check of `--laws`: do `==`, `hash`, `<` and the procs that compare for a sort keep their laws?
##
## A value equals itself, `==` works in both directions and over three values, equal values have equal hashes, and an
## order has no circles. The laws are tested with values that the program itself compares or hashes. `snapshots.nim`
## saves some of them. From time to time and at the end a process of its own calls the procs with all pairs, see
## `lawruns.nim`, so the test changes nothing in the program.

import std / [tables, strutils]
import values, code, memory, modules, symbols, laws, snapshots, messages, report

const
  MostValues = 16      ## of one pool in one test
  FirstValues = 6      ## in the first test
  KeptValues = 8       ## that stay for the next one
  MostRounds = 6
  MostRefused = 16
  FirstSamples = 256   ## these calls are all looked at

proc shownType(key: string): string =
  ## The type in the words of the program, as far as that is short.
  var s = key
  result = ""
  if s.startsWith("(ref "):
    result = "ref "
    s = s.substr(5)
  if s.startsWith("("): return result & s.substr(1, s.find({' ', ')'}) - 1)
  for i in 0 ..< s.len:
    if s[i] == '.' and i + 1 < s.len and s[i+1] in {'0'..'9'}: return result
    result.add s[i]

proc placeOf(m: Machine; decl: Cursor): SrcPos =
  ## The declaration of an instance of a generic proc has the position of its first use, which can be in the library.
  result = posOf(m.prog, decl)
  if libraryPart(result.file) >= 0:
    var n = decl
    let body = takeProcDecl(n).body
    if body.kind == TagLit: result = posOf(m.prog, body)

proc isOwn(m: Machine; source: LawSource; decl: Cursor): bool = source.own and libraryPart(placeOf(m, decl).file) < 0

proc newPool(typ: string): LawPool =
  LawPool(typ: shownType(typ), procs: [-1'i32, -1'i32, -1'i32, -1'i32, -1'i32],
          own: [false, false, false, false, false], sorts: false, values: @[], fresh: 0, seen: 0, next: 1, step: 1,
          taken: 0, refused: 0, rounds: 0, tested: 0, closed: false, skipped: "")

proc keyPool(m: Machine; typ: string): int =
  ## The pool of `==` and `hash` of the type. The other one of the two may not have been called yet.
  result = m.laws.poolOf.getOrDefault(typ, -1)
  if result >= 0: return
  var pool = newPool(typ)
  let sources = m.laws.sources
  for symbol, source in pairs(sources):
    if source.typ != typ or source.kind notin {EqualProc, HashProc} or pool.own[source.kind]: continue
    let s = m.prog.pool.symId(symbol)
    if not hasDecl(m.prog, s): continue
    pool.procs[source.kind] = procId(m, s)
    pool.own[source.kind] = isOwn(m, source, findDecl(m.prog, s))
  pool.closed = not (pool.own[EqualProc] or pool.own[HashProc]) or pool.procs[EqualProc] < 0'i32
  result = m.laws.pools.len
  m.laws.pools.add pool
  m.laws.poolOf[typ] = result

proc isOfLibrary(typ: string): bool = typ.startsWith("(") or typ.startsWith("string.0.")

proc lawToCheck*(m: Machine; p: Proc): int =
  ## The index in `laws.procs` if `p` has to keep laws, else -1.
  result = -1
  if not m.laws.on: return
  let source = m.laws.sources.getOrDefault(m.prog.pool.symString(p.sym), LawSource(kind: EqualProc, typ: ""))
  if source.typ.len == 0: return
  let own = isOwn(m, source, p.decl)
  var pool = -1
  if source.kind in {EqualProc, HashProc}: pool = keyPool(m, source.typ)
  elif own or source.kind == CompareProc and p.name == "cmp" and not isOfLibrary(source.typ):
    pool = m.laws.pools.len
    m.laws.pools.add newPool(source.typ)
    m.laws.pools[pool].procs[source.kind] = m.procIds.getOrDefault(p.sym, -1'i32)
    m.laws.pools[pool].own[source.kind] = own
  if pool < 0 or m.laws.pools[pool].closed: return
  result = m.laws.procs.len
  m.laws.procs.add CheckedProc(pool: pool, kind: source.kind, named: source.named)

proc wantsValues*(p: var LawPool): bool {.inline.} =
  inc p.seen
  result = not p.closed and p.seen >= p.next

proc nextSample*(p: var LawPool) =
  inc p.taken
  if p.taken mod FirstSamples == 0: p.step = 4 * p.step
  p.next = p.seen + p.step

proc isValue(decl: Cursor; index: int): bool =
  ## The parameter is a pointer to the value because the compiler made it one.
  var n = decl
  var k = sub(takeProcDecl(n).params)
  for _ in 1 .. index: skip k
  result = not cursorIsNil(findPragma(takeParamDecl(k).pragmas, ConstrefP))

proc parameter*(m: Machine; p: ProcObj; index: int; typ: var Cursor; size: var int): bool =
  ## The type of the value and its size. True if the register has its address.
  let ty = p.sig.params[index]
  typ = ty.cur
  size = int(ty.size)
  result = ty.kind == TAgg
  if ty.kind == TPtr and isValue(p.decl, index):
    typ = sub(ty.cur)
    size = int(tyOf(m, typ).size)
    result = true

proc addValue*(m: Machine; pool: int; p: ProcObj; index: int; v: Scalar; site: Site; hashed: bool) =
  var typ = default(Cursor)
  var size = 0
  let inMemory = parameter(m, p, index, typ, size)
  var value = SavedValue(blocks: @[], text: "", site: NoSite, hashed: false)
  let l = addr m.laws.pools[pool]
  if not v.init or not save(m, v, inMemory, size, value):
    inc l.refused
    if l.refused >= MostRefused and l.values.len == 0 and l.tested == 0:
      l.closed = true
      l.skipped = "its values are too large to be copied or lead to a variable"
    return
  if not describe(m, value, typ): return
  value.site = site
  value.hashed = hashed
  var alike = 0
  for old in l.values:
    if sameValue(old, value): return
    if old.text == value.text: inc alike
  if alike < 2 and l.values.len < MostValues:
    l.values.add value
    inc l.fresh

proc isFull*(p: LawPool): bool =
  ## The first test comes early, while the program still has all that the procs use.
  p.values.len >= (if p.rounds == 0: FirstValues else: MostValues) and p.fresh > 0

proc endRound*(p: var LawPool) =
  ## After a test. Half of the values stay, so that later ones are compared with them.
  p.tested += p.fresh
  p.fresh = 0
  inc p.rounds
  if p.rounds >= MostRounds: p.closed = true
  if p.values.len >= MostValues:
    var kept: seq[SavedValue] = @[]
    for i in 0 ..< KeptValues: kept.add p.values[2 * i + 1]
    p.values = kept

proc sign(x: int): int = (if x > 0: 1 elif x < 0: -1 else: 0)

type
  Answers* = object
    ## Of the procs for the values of one pool.
    n*: int
    equal*, less*, atMost*, compare*: seq[int]    ## n * n of them, or empty without such a proc
    hashes*, again*: seq[int]                     ## `again`: for the same value at another address
    lenient*: bool      ## the proc is `cmp` of the library, which gives 1 for values that are neither equal nor smaller
    sorts*: bool

proc findSelf(a: Answers; law: Law; list: seq[int]; good: int; dest: var BrokenLawAt): bool =
  result = false
  if list.len == 0: return
  for i in 0 ..< a.n:
    if list[i * a.n + i] != good:
      dest = BrokenLawAt(law: law, pool: 0, values: [i, -1, -1], results: [list[i * a.n + i], 0])
      return true

proc findThird(a: Answers; law: Law; list: seq[int]; dest: var BrokenLawAt): bool =
  ## `list` is 1 where the relation holds.
  result = false
  if list.len == 0: return
  for i in 0 ..< a.n:
    for j in 0 ..< a.n:
      if list[i * a.n + j] != 1 or i == j: continue
      for k in 0 ..< a.n:
        if list[j * a.n + k] == 1 and list[i * a.n + k] != 1 and k != i and k != j:
          dest = BrokenLawAt(law: law, pool: 0, values: [i, j, k], results: [0, 0])
          return true

proc findPair(a: Answers; law: Law; list: seq[int]; dest: var BrokenLawAt): bool =
  ## A pair with a wrong answer for one of the two directions.
  result = false
  if list.len == 0: return
  for i in 0 ..< a.n:
    for j in 0 ..< a.n:
      let x = list[i * a.n + j]
      let y = list[j * a.n + i]
      let isBad = case law
                  of EqualBack: x == 1 and y != 1
                  of HashEqual: x == 1 and a.hashes[i] != a.hashes[j]
                  of LessBack: x == 1 and y == 1 and i < j
                  else: sign(x) != -sign(y) and i < j
      if isBad:
        dest = BrokenLawAt(law: law, pool: 0, values: [i, j, -1], results: [x, y])
        return true

proc ties(a: Answers; less: seq[int]): seq[int] =
  result = newSeq[int](less.len)
  for i in 0 ..< a.n:
    for j in 0 ..< a.n: result[i * a.n + j] = ord(less[i * a.n + j] != 1 and less[j * a.n + i] != 1)

proc findBroken*(a: Answers; dest: var BrokenLawAt): bool =
  ## The simplest laws come first: a value alone, then two, then three.
  result = true
  var below: seq[int] = @[]
  var compare = a.compare
  if a.compare.len > 0:
    if a.lenient:
      for i in 0 ..< a.n:
        for j in 0 ..< a.n:
          if a.compare[i * a.n + j] > 0 and a.compare[j * a.n + i] > 0: compare[i * a.n + j] = 0
    below = newSeq[int](compare.len)
    for i in 0 ..< compare.len: below[i] = ord(compare[i] < 0)
    if not a.sorts and 1 notin below:   # it can count differences
      compare = @[]
      below = @[]
  if findSelf(a, EqualSelf, a.equal, 1, dest) or findSelf(a, LessSelf, a.less, 0, dest) or
      findSelf(a, AtMostSelf, a.atMost, 1, dest): return
  for i in 0 ..< a.again.len:
    if a.hashes[i] != a.again[i]:
      dest = BrokenLawAt(law: HashStays, pool: 0, values: [i, -1, -1], results: [0, 0])
      return
  if findPair(a, EqualBack, a.equal, dest) or findPair(a, LessBack, a.less, dest) or
      findPair(a, CompareBack, compare, dest) or findSelf(a, CompareSelf, compare, 0, dest): return
  if a.hashes.len > 0 and findPair(a, HashEqual, a.equal, dest): return
  if findThird(a, EqualThird, a.equal, dest) or findThird(a, LessThird, a.less, dest) or
      findThird(a, AtMostThird, a.atMost, dest) or findThird(a, CompareThird, below, dest): return
  if below.len > 0 and findThird(a, CompareTie, ties(a, below), dest): return
  if a.sorts and a.less.len > 0 and findThird(a, TieThird, ties(a, a.less), dest): return
  result = false

proc called(name, x, y: string): string = name & "(" & x & ", " & y & ")"

proc message*(b: BrokenLawAt; name: string): string =
  ## `name`: of the proc that compares.
  case b.law
  of NoLaw: ""
  of EqualSelf: "a == a is false"
  of EqualBack: "a == b is true, but b == a is false"
  of EqualThird: "a == b and b == c are true, but a == c is false"
  of HashStays: "hash(a) is another number when the same value is at another address"
  of HashEqual: "a == b is true, but hash(a) and hash(b) are different"
  of LessSelf: "a < a is true"
  of LessBack: "a < b and b < a are both true"
  of LessThird: "a < b and b < c are true, but a < c is false"
  of TieThird: "a and b are equal for `<`, b and c too, but a and c are not"
  of AtMostSelf: "a <= a is false"
  of AtMostThird: "a <= b and b <= c are true, but a <= c is false"
  of CompareSelf: called(name, "a", "a") & " is " & $b.results[0] & " and not 0"
  of CompareBack:
    if b.results[0] == b.results[1]:
      called(name, "a", "b") & " and " & called(name, "b", "a") & " are both " & $b.results[0]
    else: called(name, "a", "b") & " is " & $b.results[0] & ", but " & called(name, "b", "a") & " is " & $b.results[1]
  of CompareThird:
    called(name, "a", "b") & " and " & called(name, "b", "c") & " are below 0, but " & called(name, "a", "c") & " is not"
  of CompareTie: called(name, "a", "b") & " and " & called(name, "b", "c") & " say equal, but a and c are not"

proc culprit*(b: BrokenLawAt): LawKind =
  ## The proc that the report names first.
  case b.law
  of NoLaw, EqualSelf, EqualBack, EqualThird: EqualProc
  of HashStays, HashEqual: HashProc
  of LessSelf, LessBack, LessThird, TieThird: LessProc
  of AtMostSelf, AtMostThird: AtMostProc
  of CompareSelf, CompareBack, CompareThird, CompareTie: CompareProc

proc describeLaw*(m: Machine; r: var Report) =
  ## The procs with their places, then the values with the places where the program compared them.
  let b = m.laws.found
  let pool = addr m.laws.pools[b.pool]
  let first = culprit(b)
  r.stack = @[]
  r.omitted = 0
  let p = m.procs[pool.procs[first]]
  r.stack.add Place(pos: placeOf(m, p.decl), inlinedFrom: noPos(), procName: p.name)
  if b.law == HashEqual:
    let other = m.procs[pool.procs[EqualProc]]
    if pool.own[EqualProc]: r.steps.add Step(text: "`==` is", pos: placeOf(m, other.decl))
  if first in {LessProc, AtMostProc, CompareProc}: r.help = OrderHelp
  for i in 0 .. 2:
    if b.values[i] >= 0:
      let v = addr pool.values[b.values[i]]
      r.steps.add Step(text: $chr(ord('a') + i) & " is " & printable(shortText(v[])) & ", " &
                             (if v.hashed: "hashed" else: "compared"), pos: sitePos(m.mem, v.site))

proc printLaws*(c: LawChecks; style: Style) =
  ## At the end of the run.
  var procs, values = 0
  var notes = ""
  var json = ""
  for p in c.pools:
    if not (p.own[EqualProc] or p.own[LessProc] or p.own[AtMostProc] or p.own[HashProc] or p.own[CompareProc]): continue
    if p.tested == 0 and p.skipped.len == 0: continue
    var names = ""
    for kind in low(LawKind) .. high(LawKind):
      if p.procs[kind] >= 0'i32 and p.own[kind]:
        if names.len > 0: names.add " and "
        names.add $kind
        if p.tested > 0: inc procs
    values += p.tested
    if p.skipped.len > 0:
      notes.add "lengi: " & names & " of " & p.typ & " was not tested completely: " & printable(p.skipped) & "\n"
    if json.len > 0: json.add ','
    json.add "{\"procs\":"
    addJson json, names
    json.add ",\"type\":"
    addJson json, p.typ
    json.add ",\"values\":" & $p.tested & ",\"skipped\":"
    addJson json, p.skipped
    json.add '}'
  let line = "lengi: tested the laws of " & plural(procs, "proc") & " with " & plural(values, "value") & "\n"
  writeMessage (if style.json: "{\"note\":\"laws\",\"tests\":[" & json & "]}\n" else: line & notes)
