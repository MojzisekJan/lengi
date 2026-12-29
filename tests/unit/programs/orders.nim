{.feature: "assumeSync".}
# Runs small threads for tests/unit/torders.nim and tmodel.nim. Every argument is one thread, its steps are words of letters:
#   l V O      load the variable V (x y z) with the memory order O: r relaxed, a acquire or release, s sequentially
#              consistent, for updates also q acquire and b both, acquire and release, for compare-exchanges
#              also m relaxed with sequential consistency for a failure
#   s V O N    store the number N        e V O N   exchange        a V O N   add
#   c V O M N  compare-exchange from M to N              w V O M N   the weak one
#   f          fence        h O   the same with the order O                     n         a step on a variable of its own
#   ( and )    acquire and release a lock, t and u: the same with tryAcquire, u does nothing without the lock
#   W S B      wait for a condition under the lock, signal, broadcast
#   g V N      wait in a loop until V has the number N
#   k V N      an error if V has the number N, a read through a nil pointer
#   p and q    read and write a variable that is not atomic     o   print a letter     d   nothing but a yield
# The values that the threads have seen are printed at the end.
import std / [rawthreads, atomics, locks, cmdline, syncio]

const Most = 4

var
  vars: array[3, int]
  own: array[Most, int]
  plain = 0
  guard: Lock
  cond: Cond
  scripts: array[Most, string]
  seen: array[Most, string]
  threads: array[Most, RawThread]

proc orderOf(c: char; stores: bool): MemoryOrder =
  case c
  of 'r': moRelaxed
  of 'm': (if stores: moRelaxed else: moSequentiallyConsistent)
  of 'a': (if stores: moRelease else: moAcquire)
  of 'q': moAcquire
  of 'b': (if stores: moAcquireRelease else: moAcquire)
  else: moSequentiallyConsistent

proc number(c: char): int = ord(c) - ord('0')

proc run(arg: pointer) {.nimcall.} =
  let me = cast[int](arg)
  let s = scripts[me]
  var got = ""
  var held = false
  var i = 0
  while i < s.len:
    let v = if i + 1 < s.len and s[i+1] in {'x' .. 'z'}: ord(s[i+1]) - ord('x') else: 0
    case s[i]
    of 'l':
      got.add $atomicLoad(vars[v], orderOf(s[i+2], false))
      i += 2
    of 's':
      atomicStore vars[v], number(s[i+3]), orderOf(s[i+2], true)
      i += 3
    of 'e':
      got.add $atomicExchange(vars[v], number(s[i+3]), orderOf(s[i+2], true))
      i += 3
    of 'a':
      got.add $atomicFetchAdd(vars[v], number(s[i+3]), orderOf(s[i+2], true))
      i += 3
    of 'c', 'w':
      var expected = number(s[i+3])
      let order = orderOf(s[i+2], true)
      let other = orderOf(s[i+2], false)
      let done = if s[i] == 'c': atomicCompareExchange(vars[v], expected, number(s[i+4]), order, other)
                 else: atomicCompareExchangeWeak(vars[v], expected, number(s[i+4]), order, other)
      got.add (if done: "+" else: "-")
      got.add $expected
      i += 4
    of 'f': atomicFence moSequentiallyConsistent
    of 'h':
      atomicFence orderOf(s[i+1], true)
      i += 1
    of 'n': atomicStore own[me], i, moRelaxed
    of '(': acquire guard
    of ')': release guard
    of 't':
      held = tryAcquire(guard)
      got.add (if held: "t" else: "-")
    of 'u':
      if held: release guard
    of 'W': wait cond, guard
    of 'S': signal cond
    of 'B': broadcast cond
    of 'g':
      while atomicLoad(vars[v], moAcquire) != number(s[i+2]): cpuRelax()
      i += 2
    of 'k':
      if atomicLoad(vars[v], moSequentiallyConsistent) == number(s[i+2]): got.add $cast[ptr int](nil)[]
      i += 2
    of 'p': got.add $plain
    of 'q': plain = plain + 1
    of 'o': echo me
    of 'd': cpuRelax()
    else: discard
    inc i
  seen[me] = got

proc main() {.raises.} =
  initLock guard
  initCond cond
  let n = paramCount()
  for i in 0 ..< n: scripts[i] = paramStr(i + 1)
  for i in 0 ..< n: create threads[i], run, cast[pointer](i)
  for i in 0 ..< n: join threads[i]
  var line = ""
  for i in 0 ..< n: line.add seen[i] & " "
  echo line, vars[0], vars[1], vars[2], plain

try: main()
except: quit 9
