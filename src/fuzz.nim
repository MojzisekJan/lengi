## `lengi fuzz`: makes up inputs. An input that takes a new branch, or takes one much more often, is kept, and later
## inputs are changed copies of the kept ones.
##
## Blind changes rarely get past `if s == "NIF"`. The interpreter sees both sides of every comparison, so half of the
## changes replace something that the program has compared by what it was compared with. The words in the code that has
## run are used too.
##
## All choices depend on the seed and on the runs before, never on the time. Only the end of the search does, unless
## it is given as a number of runs.

import std / [syncio, strutils, tables, monotimes]
import values, modules, trace, inputs, hostfiles

type
  Entry = object
    text: string
    tries: int                   ## how often it was changed
    numbers: seq[NumberPair]     ## what the program compared when it read this input
    texts: seq[TextPair]

  Limits* = object
    seconds*, runs*: int         ## 0: no limit

  Repeat* = object
    ## Options for a plain run of the failing input, if the limits of the search have led to the error, or "".
    steps*, heap*: string

  Fuzzer* = ref object of Batch
    corpus: seq[Entry]
    given: string                ## the input to begin with, or ""
    seeds: seq[string]           ## files to run first
    nextSeed: int
    examples: int                ## the first entries of `corpus`, which come from `seeds`
    current*: string             ## the input of the last run
    random: uint64
    known*: seq[uint8]           ## the counts of each branch so far, see `addNew`
    branches*, runs*: int
    isNew*: bool                 ## a method `inspect` has seen something new
    words: seq[string]
    wordSet: Table[string, bool]
    consts: Table[SymId, bool]   ## those that were searched for words
    refused: Table[uint64, bool] ## the unsupported features that were shown
    start: int64
    nextLine: int                ## the number of runs after which the next line about the state is due
    limits: Limits
    answer: int32                ## the file for the failing input, see `writeAnswer`. The runs do not have it
    repeat: Repeat
    patience: int64              ## how many nanoseconds a run may take while the failing input is made shorter

const
  MaxInput = 4096
  MaxWord = 16
  MaxWords = 1024
  ReduceRuns = 3000
  ReduceSeconds = 60'i64

proc setUp*(f: Fuzzer; seeds: seq[string]; seed: int; limits: Limits; answer: int32; repeat: Repeat; given = "") =
  ## `given` is the first input if it is not empty.
  f.corpus = @[]
  f.seeds = seeds
  f.current = ""
  f.given = given
  f.random = uint64(seed) * 0x9E3779B97F4A7C15'u64 + 0x2545F4914F6CDD1D'u64
  f.known = newSeq[uint8](Counters)
  f.words = @[]
  f.wordSet = initTable[string, bool]()
  f.consts = initTable[SymId, bool]()
  f.refused = initTable[uint64, bool]()
  f.start = ticks(getMonoTime())
  f.nextLine = 1024
  f.limits = limits
  f.answer = answer
  f.repeat = repeat

proc newFuzzer*(seeds: seq[string]; seed: int; limits: Limits; answer: int32; repeat: Repeat): Fuzzer =
  result = Fuzzer(shared: nil, trace: nil)
  setUp result, seeds, seed, limits, answer, repeat

proc below(f: Fuzzer; n: int): int =
  ## 0 ..< n
  f.random = f.random xor (f.random shr 12)
  f.random = f.random xor (f.random shl 25)
  f.random = f.random xor (f.random shr 27)
  result = int(((f.random * 0x2545F4914F6CDD1D'u64) shr 33) mod uint64(max(n, 1)))

# The words of the program

proc addWord(f: Fuzzer; w: string) =
  if w.len == 0 or w.len > MaxWord or f.words.len >= MaxWords or f.wordSet.hasKey(w): return
  f.wordSet[w] = true
  f.words.add w

proc collectWords(f: Fuzzer; p: Program; n: Cursor) =
  ## Literals, and those of the constants that are used here.
  case n.kind
  of StrLit: addWord f, strVal(n, p.pool)
  of CharLit: addWord f, $charLit(n)
  of IntLit, UIntLit:
    var t = emptyText()
    let bits = if n.kind == IntLit: cast[uint64](intVal(n)) else: uintVal(n)
    if packedText(bits, t): addWord f, toString(t)
  of Symbol:
    let s = symId(n, p.pool)
    if hasDecl(p, s) and not f.consts.hasKey(s):
      f.consts[s] = true
      let d = findDecl(p, s)
      if d.stmtKind == ConstS: collectWords f, p, d
  of TagLit:
    var k = sub(n)
    while k.hasMore:
      collectWords f, p, k
      skip k
  else: discard

method learn*(f: Fuzzer; p: Program; decl: Cursor) =
  collectWords f, p, decl

# Changes of an input

proc cut(s: string; first, n: int): string =
  ## Without `n` characters from `first`.
  s.substr(0, first - 1) & s.substr(first + n)

proc insert(s: string; at: int; what: string): string = s.substr(0, at - 1) & what & s.substr(at)

proc replaced(s: string; at, n: int; what: string): string = s.substr(0, at - 1) & what & s.substr(at + n)

proc findFrom(f: Fuzzer; s, what: string): int =
  ## One of the places where `what` is, or -1.
  result = -1
  if what.len == 0 or what.len > s.len: return
  let start = below(f, s.len)
  if start >= 0: result = s.find(what, start)
  if result < 0: result = s.find(what)
  if result < 0: result = toLowerAscii(s).find(toLowerAscii(what))   # many programs compare lower case

proc bytesOf(x: uint64; n: int; swapped: bool): string =
  result = ""
  for i in 0 ..< n:
    let k = if swapped: n - 1 - i else: i
    result.add chr(int((x shr uint64(8 * k)) and 0xff'u64))

proc width(x: uint64): int =
  ## Bytes that the number needs, also as a negative one.
  let small = min(x, 0'u64 - x)
  if small < 256'u64: 1 elif small < 65536'u64: 2 elif small < 0x1_0000_0000'u64: 4 else: 8

proc swap(f: Fuzzer; s: var string; old, now: string): bool =
  let at = findFrom(f, s, old)
  result = at >= 0
  if result: s = replaced(s, at, old.len, now)

proc useNumbers(f: Fuzzer; s: var string; pair: NumberPair): bool =
  ## Replaces the number that the program has read by the one it was compared with, or by a neighbour of it.
  var a = pair.a
  var b = pair.b
  if below(f, 2) == 0:
    a = pair.b
    b = pair.a
  var x, y = emptyText()
  if packedText(a, x) and packedText(b, y): return swap(f, s, toString(x), toString(y))
  if below(f, 3) == 0: b = b + uint64(below(f, 3)) - 1'u64
  let n = max(width(a), width(b))
  if n == 1 and swap(f, s, bytesOf(a, 1, false), bytesOf(b, 1, false)): return true
  if below(f, 2) == 0 and swap(f, s, $cast[int64](a), $cast[int64](b)): return true
  if n > 1:
    let swapped = below(f, 2) == 0
    if swap(f, s, bytesOf(a, n, swapped), bytesOf(b, n, swapped)): return true
  if a == uint64(s.len) and b < uint64(MaxInput):
    if b < a: s.setLen int(b)
    else: s.add repeat('0', int(b - a))
    return true
  result = false

proc useTexts(f: Fuzzer; s: var string; pair: TextPair): bool =
  var a = toString(pair.a)
  var b = toString(pair.b)
  if findFrom(f, s, a) < 0 or (findFrom(f, s, b) >= 0 and below(f, 2) == 0):
    let c = a
    a = b
    b = c
  if swap(f, s, a, b): return true
  s = insert(s, below(f, s.len + 1), if b.len > 0: b else: a)
  result = true

proc randomChar(f: Fuzzer): char =
  if below(f, 3) > 0: chr((32 + below(f, 95)) and 255) else: chr(below(f, 256) and 255)

proc useComparison(f: Fuzzer; s: var string; e: Entry): bool =
  let n = e.numbers.len + 4 * e.texts.len   # there are far fewer texts, and they tell more
  if n == 0: return false
  let i = below(f, n)
  if i < e.numbers.len: useNumbers(f, s, e.numbers[i])
  else: useTexts(f, s, e.texts[(i - e.numbers.len) div 4])

proc changeBlindly(f: Fuzzer; s: var string) =
  const Numbers = ["0", "-1", "1", "255", "256", "65536", "2147483648", "-2147483649", "9223372036854775807",
                   "9223372036854775808", "18446744073709551616", "1e999"]
  let at = below(f, s.len)
  let n = min(1 + below(f, 1 shl below(f, 7)), s.len - at)
  case (if s.len == 0: 2 else: below(f, 10))
  of 0: s[at] = chr((ord(s[at]) xor (1 shl below(f, 8))) and 255)
  of 1: s[at] = randomChar(f)
  of 2: s = insert(s, below(f, s.len + 1), $randomChar(f))
  of 3, 4: s = cut(s, at, n)
  of 5: s = insert(s, below(f, s.len + 1), s.substr(at, at + n - 1))
  of 6: s = insert(s, at, repeat(s.substr(at, at + n - 1), 1 + below(f, 1 shl below(f, 7))))
  of 7: s[at] = chr((ord(s[at]) + below(f, 9) - 4) and 255)
  of 8: s = replaced(s, at, (if s[at] in {'0'..'9'}: n else: 0), Numbers[below(f, Numbers.len)])
  else:
    let other = f.corpus[below(f, f.corpus.len)].text
    let k = below(f, other.len)
    s = s.substr(0, at - 1) & other.substr(k)

proc choose(f: Fuzzer): int =
  ## One of the given examples, or of two entries the one that was used less.
  if f.examples > 0 and below(f, 4) == 0: return below(f, f.examples)
  result = below(f, f.corpus.len)
  let other = below(f, f.corpus.len)
  if f.corpus[other].tries < f.corpus[result].tries: result = other

proc changed(f: Fuzzer): string =
  let i = choose(f)
  inc f.corpus[i].tries
  result = f.corpus[i].text
  for _ in 1 .. 1 shl below(f, 3):
    let way = below(f, 8)
    if way < 4 and useComparison(f, result, f.corpus[i]): discard
    elif way == 4 and f.words.len > 0:
      result = insert(result, below(f, result.len + 1), f.words[below(f, f.words.len)])
    else: changeBlindly f, result
  if result.len > MaxInput: result.setLen MaxInput

# The search

proc hexName(h: uint64): string =
  result = ""
  for i in 0 .. 7: result.add "0123456789abcdef"[int((h shr uint64(60 - 4 * i)) and 15'u64)]

method addPairs*(f: Fuzzer; numbers: var seq[NumberPair]; texts: var seq[TextPair]) {.base.} =
  ## What else was compared in the last run.
  discard

proc keep(f: Fuzzer) =
  ## The last run did something new.
  var e = Entry(text: f.current, tries: 0, numbers: @[], texts: @[])
  if f.trace != nil:
    e.numbers = numbersOf(f.trace)
    e.texts = textsOf(f.trace)
    addPairs f, e.numbers, e.texts
  f.corpus.add e

proc state(f: Fuzzer): string =
  let seconds = float(ticks(getMonoTime()) - f.start) / 1e9
  result = plural(f.runs, "run") & " in " & formatFloat(seconds, ffDecimal, 1) & " s, " & $f.branches &
    " branches"

method leave*(f: Fuzzer) {.base.} =
  ## The new process closes the files that belong to the search.
  discard

method inspect*(f: Fuzzer; text: string; r: var RunResult) {.base.} =
  ## The program has run with the input `text`. May change the result.
  discard

method showFound*(f: Fuzzer) {.base.} = showRun f
  ## After the last run with the input that was found.

method isUseless*(f: Fuzzer): bool {.base.} = false
  ## More inputs cannot find anything.

method lastWords*(f: Fuzzer): string {.base.} = "lengi: no error. "

proc start(f: Fuzzer; text: string): bool =
  ## True in the new process.
  result = startRun(f, text)
  if result:
    discard hostClose(f.answer)
    leave f

proc attempt(f: Fuzzer; text: string; key: uint64; same: var bool): bool =
  ## True in the new process. `same`: the input leads to the same error.
  if start(f, text): return true
  f.until = f.startTime + f.patience
  var r = default(RunResult)
  discard finishRun(f, r)
  inspect f, text, r
  inc f.runs
  same = not r.stopped and r.verdict == Failing and r.key == key
  result = false

proc hasTime(f: Fuzzer; last: int; start: int64): bool =
  ## For another run that makes the input shorter. One that ends in an endless loop can take seconds.
  f.runs < last and ticks(getMonoTime()) - start < ReduceSeconds * 1_000_000_000'i64

proc reduce(f: Fuzzer; key: uint64): bool =
  ## Makes the failing input shorter and simpler as long as the error stays. True in a new process.
  let last = f.runs + ReduceRuns
  let start = ticks(getMonoTime())
  var same = false
  var size = max(f.current.len div 2, 1)
  while f.current.len > 0 and hasTime(f, last, start):
    var at = 0
    var shorter = false
    while at < f.current.len and hasTime(f, last, start):
      let next = cut(f.current, at, size)
      if attempt(f, next, key, same): return true
      if same:
        f.current = next
        shorter = true
      else: at += size
    if size > 1: size = size div 2
    elif not shorter: break
  for i in 0 ..< f.current.len:
    for c in ['0', 'a', ' ']:
      if f.current[i] == c or not hasTime(f, last, start): break
      var next = f.current
      next[i] = c
      if attempt(f, next, key, same): return true
      if same:
        f.current = next
        break
  result = attempt(f, f.current, key, same)   # for its output

proc writeAnswer(f: Fuzzer; options: string; key: uint64): bool =
  ## For the process that started the search and is not in the sandbox. See `readAnswer`.
  writeAll(f.answer, options & "\n" & hexName(key) & "\n" & f.current)

proc readAnswer*(file: int32; allowed: Repeat; options, name, input: var string): bool =
  ## False if the text cannot come from a search. A program in the sandbox can write to the file, by `/proc` or by a
  ## program that it starts, so nothing in it may be trusted.
  let s = contents(file)
  let first = s.find('\n')
  let second = first + 1 + 8
  if first < 0 or second >= s.len or s[second] != '\n': return false
  for i in first + 1 ..< second:
    if s[i] notin {'0'..'9', 'a'..'f'}: return false
  options = s.substr(0, first - 1)
  name = s.substr(first + 1, second - 1)
  input = s.substr(second + 1)
  result = options.len == 0 or options == allowed.steps or options == allowed.heap

proc shown*(s: string): string =
  const Most = 100
  if s.len <= Most: escape(s) else: escape(s.substr(0, Most - 1)) & "... (" & $s.len & " bytes)"

proc found(f: Fuzzer; r: RunResult): bool =
  let before = state(f)
  let heapRefused = r.heapRefused
  f.patience = 2 * (ticks(getMonoTime()) - f.startTime) + 5_000_000_000'i64
  if reduce(f, r.key): return true
  showFound f
  let options = if r.key == errorKey(StepLimit, []): f.repeat.steps elif heapRefused: f.repeat.heap else: ""
  if not writeAnswer(f, options, r.key): quit "lengi: the input could not be kept", 2
  stderr.write "lengi: found after " & before & "\n"
  flushFile stderr
  quit 101

proc isDone(f: Fuzzer): bool =
  (f.limits.runs > 0 and f.runs >= f.limits.runs) or
    (f.limits.seconds > 0 and ticks(getMonoTime()) - f.start >= int64(f.limits.seconds) * 1_000_000_000'i64)

proc judge(f: Fuzzer; r: RunResult): bool =
  ## Of the last run. True in a new process.
  let isSeed = f.nextSeed > 0 and f.runs <= f.seeds.len
  if r.verdict == Failing: return found(f, r)
  if r.verdict == Unknown and not f.refused.hasKey(r.key):
    f.refused[r.key] = true
    showRun f
  let isNew = f.trace != nil and addNew(f.known, f.trace, f.branches)
  if isNew or f.isNew or (f.trace == nil and isSeed) or f.corpus.len == 0:
    keep f
    if isSeed: inc f.examples
  if f.runs == f.nextLine:
    f.nextLine = 2 * f.nextLine
    stderr.write "lengi: " & state(f) & "\n"
    flushFile stderr
  result = false

method runNext*(f: Fuzzer): bool =
  var r = default(RunResult)
  if finishRun(f, r):
    f.isNew = false
    inspect f, f.current, r
    inc f.runs
    if r.stopped:
      if ticks(getMonoTime()) - f.startTime > 1_000_000_000'i64:
        stderr.write "lengi: the last run was still waiting, its input: " & shown(f.current) & "\n"
    elif judge(f, r): return true
  if isDone(f) or isUseless(f):
    stderr.write lastWords(f) & state(f) & "\n"
    flushFile stderr
    quit(if f.refused.len > 0: 103 else: 0)
  if f.given.len > 0:
    f.current = f.given
    f.given = ""
  elif f.nextSeed < f.seeds.len:
    try: f.current = readFile(f.seeds[f.nextSeed])
    except: quit "lengi: cannot read " & f.seeds[f.nextSeed], 2
    inc f.nextSeed
  elif f.corpus.len > 0: f.current = changed(f)
  if f.limits.seconds > 0: f.until = f.start + int64(f.limits.seconds) * 1_000_000_000'i64
  result = start(f, f.current)
