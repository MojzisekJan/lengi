## `time.h`. The clocks follow the simulated time, the calendar is that of the host.

import platform, values, memory, code, cnames, transfer, externs

const
  TmSize = 56
  TmFields = 36        ## nine numbers, then `tm_gmtoff` at 40 and `tm_zone` at 48
  Second = 1_000_000_000'i64

proc hostLocaltime(t, tm: pointer): unchecked pointer {.importc: "localtime_r", header: "<time.h>".}
proc hostGmtime(t, tm: pointer): unchecked pointer {.importc: "gmtime_r", header: "<time.h>".}
proc hostTzset() {.importc: "tzset", header: "<time.h>".}
proc hostMktime(tm: pointer): int {.importc: "mktime", header: "<time.h>".}
proc hostTimegm(tm: pointer): int {.importc: "timegm", header: "<time.h>".}
proc hostStrftime(buf: pointer; n: uint; format, tm: pointer): uint {.importc: "strftime", header: "<time.h>".}
proc hostGetres(clock: int32; ts: pointer): int32 {.importc: "clock_getres", header: "<time.h>".}

proc putCalendar(m: Machine; h: var Host; p: Pointer; tm: Buffer): Failure =
  ## `tm_zone` points into the C library, so the program gets a copy of the name.
  const Room = 32
  result = put(m, p, tm, TmSize - 8)
  if result.failed: return
  var address = 0'u64
  for i in 0 ..< 8: address = address or (uint64(tm[48 + i]) shl uint64(8 * i))
  var zone = number(0)
  if address != 0'u64:
    let name = $cast[cstring](address)
    var bytes = buffer(Room)
    for i in 0 ..< min(name.len, Room - 1): bytes[i] = uint8(ord(name[i]))
    let place = ownPlace(m, h, "tm_zone " & name, Room)
    zone = toScalar(place)
    result = put(m, place, bytes, Room)
  if not result.failed: result = storeScalar(m.mem, p + 48, 8, 8, zone)

proc calendarTime(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  var t: Buffer = @[]
  result = fetch(m, toPointer(a[0]), 8, t)
  if result.failed: return
  var tm = buffer(TmSize)
  if f == FnLocaltime: hostTzset()     # `localtime_r` need not look at `TZ`
  let r = if f in {FnLocaltime, FnLocaltimeR}: hostLocaltime(data(t), data(tm)) else: hostGmtime(data(t), data(tm))
  keepErrno m, h
  if r == nil: return
  dest = if f in {FnLocaltime, FnGmtime}: toScalar(ownPlace(m, h, "gmtime", TmSize)) else: a[1]
  result = putCalendar(m, h, toPointer(dest), tm)

proc putInt(data: var Buffer; at: int; x: int32) =
  for i in 0 ..< 4: data[at + i] = uint8((cast[uint32](x) shr uint32(8 * i)) and 0xff'u32)

proc fromCalendar(m: Machine; h: var Host; f: CFn; p: Pointer; dest: var Scalar): Failure =
  ## It does not read the day of the week and of the year.
  var part: Buffer = @[]
  var tm = buffer(TmSize)
  result = fetch(m, p, 24, part)
  for i in 0 ..< part.len: tm[i] = part[i]
  if not result.failed: result = fetch(m, p + 32, 4, part)
  if result.failed: return
  for i in 0 ..< 4: tm[32 + i] = part[i]
  putInt tm, 24, -1     # the day of the week stays like this if the call fails
  dest = number(if f == FnMktime: hostMktime(data(tm)) else: hostTimegm(data(tm)))
  keepErrno m, h
  if tm[24] != 0xff'u8: result = putCalendar(m, h, p, tm)

const
  Zone = -1            ## `%z`, `%Z` or `%+`, whose zone the program cannot give
  Sec = 1              ## one bit for each field of `struct tm`, in their order
  Min = 2
  Hour = 4
  Day = 8
  Month = 16
  Year = 32
  Weekday = 64
  Yearday = 128
  AllFields = 511

proc fieldsOf(conversion: char): int =
  case conversion
  of 'S': Sec
  of 'M': Min
  of 'H', 'I', 'k', 'l', 'p', 'P': Hour
  of 'R': Hour or Min
  of 'T', 'r', 'X': Hour or Min or Sec
  of 'd', 'e': Day
  of 'm', 'b', 'B', 'h': Month
  of 'y', 'Y', 'C': Year
  of 'D', 'F', 'x': Year or Month or Day
  of 'a', 'A', 'u', 'w': Weekday
  of 'j': Yearday
  of 'U', 'W': Weekday or Yearday
  of 'G', 'g', 'V': Year or Weekday or Yearday
  of 'c': Year or Month or Day or Weekday or Hour or Min or Sec
  of 'n', 't', '%': 0
  of 'z', 'Z', '+': Zone
  else: AllFields

proc usedFields(format: Buffer): int =
  ## The fields that `strftime` reads for this format, or `Zone`.
  result = 0
  var i = 0
  while i < format.len:
    if format[i] == uint8('%'):
      inc i
      while i < format.len and char(format[i]) in {'_', '-', '^', '#', ':', '0'..'9', 'E', 'O'}: inc i
      if i >= format.len or format[i] == 0'u8: return
      let fields = fieldsOf(char(format[i]))
      if fields == Zone: return Zone
      result = result or fields
    inc i

proc formatTime(m: Machine; a: Regs; dest: var Scalar): Failure =
  const Largest = 65536'u64
  var format: Buffer = @[]
  var tm = buffer(TmSize)
  let place = toPointer(a[3])
  result = fetchCString(m, toPointer(a[2]), format)
  if not result.failed: result = checkRead(m.mem, place, TmFields)
  if result.failed: return
  let fields = usedFields(format)
  if fields == Zone: return failure(Unsupported, "strftime with the time zone")
  for i in 0 ..< TmFields div 4:
    if (fields and (1 shl i)) == 0: continue
    var part: Buffer = @[]
    result = fetch(m, place + 4 * i, 4, part)
    if result.failed: return
    for k in 0 ..< 4: tm[4 * i + k] = part[k]
  let room = min(a[1].bits, Largest)
  var text = buffer(int(room))
  text[0] = 1'u8       # an empty result puts a zero here
  let n = int(hostStrftime(data(text), uint(room), data(format), data(tm)))
  dest = number(n)
  if n > 0 or room > 0'u64 and text[0] == 0'u8: result = put(m, toPointer(a[0]), text, n + 1)

proc readClock(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  let clock = clockKind(int(int32Of(a[0])))
  if clock == NoClock:
    setErrno m, h, EINVAL
    dest = number(-1)
    return ok()
  result = putTime(m, toPointer(a[1]), case clock
                                       of RealClock: h.realStart + h.elapsed
                                       of ProcessClock: h.processorTime
                                       of ThreadClock: h.threadTime
                                       else: h.monotonicStart + h.elapsed)

proc timeCall*(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  result = ok()
  let now = h.realStart + h.elapsed
  case f
  of FnClockGettime: result = readClock(m, h, a, dest)
  of FnClockGetres:
    var time = buffer(16)
    dest = number(int(hostGetres(int32Of(a[0]), data(time))))
    keepErrno m, h
    if dest.bits == 0'u64 and a[1].bits != 0'u64: result = put(m, toPointer(a[1]), time, 16)
  of FnTimespecGet:
    if int32Of(a[1]) == 1'i32:   # TIME_UTC
      dest = number(1)
      result = putTime(m, toPointer(a[0]), now)
  of FnGettimeofday:
    if a[1].bits != 0'u64: return failure(Unsupported, "gettimeofday with a time zone")
    let p = toPointer(a[0])
    result = storeScalar(m.mem, p, 8, 8, number(int(now div Second)))
    if not result.failed:
      result = storeScalar(m.mem, p + 8, MicrosecondSize, MicrosecondSize, number(int(now mod Second div 1000'i64)))
    touch m, p, 16, true
  of FnTime:
    dest = number(int(now div Second))
    if a[0].bits != 0'u64:
      result = storeScalar(m.mem, toPointer(a[0]), 8, 8, dest)
      touch m, toPointer(a[0]), 8, true
  of FnClock: dest = number(int(h.processorTime div 1000'i64))
  of FnTzset: hostTzset()
  of FnLocaltimeR, FnGmtimeR, FnLocaltime, FnGmtime: result = calendarTime(m, h, f, a, dest)
  of FnMktime, FnTimegm: result = fromCalendar(m, h, f, toPointer(a[0]), dest)
  of FnStrftime: result = formatTime(m, a, dest)
  else: result = misplaced(f)
