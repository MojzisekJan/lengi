## What a run did, for `lengi fuzz`: how often each branch was taken, and what the program compared. The run writes it
## into memory that it shares with the process that chooses the next input.
##
## A branch is counted by the hash of its place, so two branches can share a counter. With 65536 counters and the few
## thousand branches of a parser this is rare.

const
  Counters* = 1 shl 16
  MaxNumbers = 1024
  MaxTexts = 256
  MaxText* = 32             ## longer texts are cut
  Places = 1 shl 12
  PairsPerPlace = 16        ## so that one loop does not fill the list

type
  NumberPair* = object
    a*, b*: uint64

  Text* = object
    len*: int32
    chars*: array[MaxText, char]

  TextPair* = object
    a*, b*: Text

  Trace* = object
    counters: array[Counters, uint8]
    touched: array[Counters, int32]        ## the counters that are not 0
    touchedCount: int32
    numberCount, textCount: int32
    numbers: array[MaxNumbers, NumberPair]
    texts: array[MaxTexts, TextPair]
    perPlace: array[Places, uint8]         ## pairs of each place
    usedPlaces: array[MaxNumbers, int32]

  TracePtr* = unchecked ptr Trace

proc reset*(t: TracePtr) =
  for i in 0 ..< int(t.touchedCount): t.counters[int(t.touched[i])] = 0'u8
  for i in 0 ..< int(t.numberCount): t.perPlace[int(t.usedPlaces[i])] = 0'u8
  t.touchedCount = 0'i32
  t.numberCount = 0'i32
  t.textCount = 0'i32

proc mix(x: uint64): uint64 {.inline.} =
  let y = (x xor (x shr 32)) * 0x9E3779B97F4A7C15'u64
  result = y xor (y shr 29)

proc place*(symbol: uint32; pc: int): uint64 {.inline.} = (uint64(symbol) shl 40) or (uint64(pc) shl 20)

proc noteBranch*(t: TracePtr; place: uint64; outcome: int) {.inline.} =
  ## `outcome`: 0 and 1 for a condition, or the number of the arm of a `case`.
  let i = int(mix(place + uint64(outcome)) and uint64(Counters - 1))
  let n = t.counters[i]
  if n == 0'u8:
    t.touched[int(t.touchedCount)] = int32(i)
    inc t.touchedCount
  if n < 255'u8: t.counters[i] = n + 1'u8

proc noteNumbers*(t: TracePtr; place, a, b: uint64) =
  if a == b or t.numberCount == int32(MaxNumbers): return
  let p = int(mix(place) and uint64(Places - 1))
  if t.perPlace[p] >= uint8(PairsPerPlace): return
  let n = int(t.numberCount)
  t.usedPlaces[n] = int32(p)
  inc t.perPlace[p]
  t.numbers[n] = NumberPair(a: a, b: b)
  inc t.numberCount

proc add*(t: var Text; c: char) =
  if t.len < int32(MaxText):
    t.chars[int(t.len)] = c
    inc t.len

proc emptyText*(): Text = default(Text)

proc `==`*(a, b: Text): bool =
  if a.len != b.len: return false
  for i in 0 ..< int(a.len):
    if a.chars[i] != b.chars[i]: return false
  result = true

proc noteTexts*(t: TracePtr; a, b: Text) =
  if t.textCount == int32(MaxTexts) or a == b: return
  let n = int(t.textCount)
  if n > 0 and t.texts[n-1].a == a and t.texts[n-1].b == b: return
  t.texts[n] = TextPair(a: a, b: b)
  inc t.textCount

proc packedText*(bits: uint64; dest: var Text): bool =
  ## A short string of the library is one number: the length and up to 7 characters.
  dest = emptyText()
  let n = int(bits and 0xff'u64)
  if n < 1 or n > 7: return false
  for i in 1 .. 7:
    let c = chr(int((bits shr uint64(8 * i)) and 0xff'u64))
    if (i <= n) != (c != '\0'): return false
    if i <= n: dest.add c
  result = true

proc toString*(t: Text): string =
  result = ""
  for i in 0 ..< int(t.len): result.add t.chars[i]

proc steps(count: uint8): uint8 {.inline.} =
  ## One bit for a range of counts: 1, 2, 3, 4 to 7, 8 to 15, 16 to 31, 32 to 127 and more. A loop that runs once more
  ## is nothing new, one that runs twice as often is.
  if count >= 128'u8: 128'u8
  elif count >= 32'u8: 64'u8
  elif count >= 16'u8: 32'u8
  elif count >= 8'u8: 16'u8
  elif count >= 4'u8: 8'u8
  elif count == 3'u8: 4'u8
  else: count

proc addNew*(known: var seq[uint8]; t: TracePtr; branches: var int): bool =
  ## Adds what the run reached. True if something was new. `branches` counts those that were reached at all.
  result = false
  for k in 0 ..< int(t.touchedCount):
    let i = int(t.touched[k])
    let bit = steps(t.counters[i])
    if (known[i] and bit) == 0'u8:
      if known[i] == 0'u8: inc branches
      known[i] = known[i] or bit
      result = true

proc numbersOf*(t: TracePtr): seq[NumberPair] =
  result = @[]
  for i in 0 ..< int(t.numberCount): result.add t.numbers[i]

proc textsOf*(t: TracePtr): seq[TextPair] =
  result = @[]
  for i in 0 ..< int(t.textCount): result.add t.texts[i]
