# lengi guide

This guide describes the checks, options and limits of lengi. The [README](../README.md) covers the build and a first example.

## What it checks

lengi checks every memory access and most operations that are undefined in C. Memory that is written as one type and read as
another is not reported. The program is stopped at the first error, and the report starts with one of these kinds:

| Kind | Meaning |
|---|---|
| [`null-access`](#null-access) | a read or write through a nil pointer |
| [`invalid-pointer`](#invalid-pointer) | the address does not belong to any variable or heap block |
| [`use-after-free`](#use-after-free) | the block was freed, or the variable is out of scope |
| [`out-of-bounds`](#out-of-bounds) | the access is outside of the block the pointer belongs to |
| [`misaligned`](#misaligned) | the address is not a multiple of the alignment of the type |
| [`write-to-const`](#write-to-const) | a write to a constant or a string literal |
| [`uninit-use`](#uninit-use) | a value that was never set is used in a comparison, in arithmetic, as an address or in a C call |
| [`invalid-value`](#invalid-value) | a bool that is not 0 or 1, or an enum with a value it does not have, is read from memory |
| [`double-free`](#double-free) | a block is freed a second time |
| [`invalid-free`](#invalid-free) | the pointer is not the start of a heap block |
| [`bad-call`](#bad-call) | a call through a wrong proc pointer, or one that the called function does not allow |
| [`div-by-zero`](#div-by-zero) | a division by 0 |
| [`bad-shift`](#bad-shift) | the shift amount is negative, or not less than the number of bits |
| [`bad-conversion`](#bad-conversion) | a float is converted to an integer type that cannot hold its value |
| [`unreachable`](#unreachable) | a proc that must return a value ended without one |
| [`step-limit`](#step-limit) | the program reached the limit of `--max-steps` |
| [`stack-overflow`](#stack-overflow) | the calls are too deep, most likely an endless recursion |
| [`overlap`](#overlap) | `copyMem` or a string function of C copies between two overlapping parts of the same block |
| [`data-race`](#data-race) | two threads access the same bytes and nothing puts these accesses in an order. At least one is a write, and at least one is not atomic |
| [`deadlock`](#deadlock) | all threads wait for something that only another waiting thread can do |
| [`lock-order`](#lock-order) | threads acquire the same locks in different orders, which can end in a deadlock |
| [`held-lock`](#held-lock) | a thread ends without releasing a lock |
| [`unfinished-thread`](#unfinished-thread) | the program ends before a thread that it created |
| [`leak`](#leak) | at the end the program cannot reach a heap block that was not freed, only with `--leaks` |
| [`unsupported`](#unsupported) | the program needs a feature that is not implemented in lengi, this is not an error in the program |

## Options

```
lengi [options] prog.nim [args]
lengi [options] DIR [args]
lengi test [options] FOLDER
```

A `.nim` file is compiled first. The compiled files are written to `nimcache/lengi/` in the current folder. `DIR` is a folder with the `*.c.nif`
files of a program that is already compiled. The default allocator is not supported, so such a program must be
compiled with `-d:useMimalloc`. The name [`lengi`](#unsupported) is defined as in the first case:

```
nimony c -d:useMimalloc -d:lengi --nimcache:nimcache scores.nim
lengi nimcache/c/scoif5d3u        # the folder of the main module
```

`lengi test FOLDER` runs every program `t*.nim` of the folder, without those in folders below it. Each one runs in a process of
its own with an empty input. The options apply to all of them, so `lengi test --leaks --many-seeds:20 tests` checks for leaks and
tries 20 thread orders in each program. The exit code is 0 if all programs pass and 101 if one fails. A compile error or an exit
code other than 0 also counts as a failure. The exit code is 103 if a program is not supported and all others pass, and 2 if the
folder cannot be read or has no such programs.

| Option | Meaning |
|---|---|
| `-d:NAME`, `--define:NAME`, `--path:DIR` | passed to the compiler |
| `--nimony:FILE` | the compiler. Default: the variable `NIMONY`, then `nimony` in `PATH` |
| `--leaks` | report memory leaks at the end |
| `--track:N` | print the [history](#history-of-a-block) of heap block N |
| `--track:N+OFFSET`, `--track:NAME` | print [who wrote](#who-wrote-a-value) these bytes of heap block N, or this variable, last |
| `--costs` | print the [costs of the heap blocks](#costs-of-heap-blocks) by source line at the end |
| `--seed:N` | use another order of the threads and other addresses, default 0 |
| `--many-seeds:N` | try the seeds 0 to N - 1, then show the first run that fails, or the last one. `--seed` is ignored |
| `--max-steps:N` | stop after N calls and jumps backwards, default 0: no limit |
| `--max-heap:N` | `malloc` returns nil when the program needs more than N megabytes, default 0: no limit. `-d:nimMaxHeap=N` does the same |
| `--sandbox`, `--sandbox:FOLDER` | protect the real files, see [Sandbox](#sandbox) |
| `--format:json` | write every report as one JSON object on a line of stderr |
| `--color:auto`, `always`, `never` | default: colours on a terminal, unless `NO_COLOR` is set |
| `--version` | print the commit of lengi and the commit of the Nimony checkout that it was built with |

| Exit code | Meaning |
|---|---|
| 101 | an error was found |
| 102 | leaks were found |
| 103 | the program needs a feature that is not supported |
| 2 | wrong option, or the program does not compile |
| other | the exit code of the program |

## Examples

Below the kind of error, `at` is the place of the wrong access, and the lines with `called from` are the calls that led to it.
Every report ends with a `help:` line about the usual cause. Many also have a line that begins with `see` and names an option
that shows more. Both are omitted here. If a proc of the program allocated or freed the block for another one, `called from`
lines below `allocated at` and `freed at` name up to two callers, without those that the stack of the error shows anyway. These
programs are tests in `tests/bad`, except the one for `unreachable`, which is written in Leng and is in
`tests/leng/unreachable`.

### null-access

```nim
import std/syncio
var p: unchecked ptr int = nil
echo p[]
```

```
$ lengi null_access.nim
lengi: error: null-access: 8-byte read through a nil pointer
  at null_access.nim(3, 6) in the top level of null_access.nim
    3 | echo p[]
      |      ^
```

### invalid-pointer

```nim
import std/syncio
let p = cast[ptr int](0x4000)
echo p[]
```

```
$ lengi invalid_pointer.nim
lengi: error: invalid-pointer: 8-byte read at address 16384, which is not a pointer to anything
  at invalid_pointer.nim(3, 6) in the top level of invalid_pointer.nim
    3 | echo p[]
      |      ^
```

### use-after-free

The seq has no room for a fourth value. `add` moves it to a bigger block and frees the old one, but `first` still points to the
old block.

```nim
import std/syncio
var s = @[1, 2, 3]
let first = addr s[0]
s.add 4
echo first[]
```

```
$ lengi use_after_free.nim
lengi: error: use-after-free: 8-byte read of released heap block of 24 bytes
  at use_after_free.nim(5, 6) in the top level of use_after_free.nim
    5 | echo first[]
      |      ^
  allocated at use_after_free.nim(2, 5)
    2 | var s = @[1, 2, 3]
      |     ^
  freed at use_after_free.nim(4, 3)
    4 | s.add 4
      |   ^
```

### out-of-bounds

The error is also reported when the address belongs to another block.

```nim
import std/syncio
let p = cast[ptr UncheckedArray[int]](alloc0(4 * sizeof(int)))
echo p[4]
dealloc p
```

```
$ lengi out_of_bounds.nim
lengi: error: out-of-bounds: 8-byte read at offset 32 of heap block of 32 bytes
  at out_of_bounds.nim(3, 6) in the top level of out_of_bounds.nim
    3 | echo p[4]
      |      ^
  allocated at out_of_bounds.nim(2, 39)
    2 | let p = cast[ptr UncheckedArray[int]](alloc0(4 * sizeof(int)))
      |                                       ^
```

### misaligned

```nim
import std/syncio
var bytes: array[16, uint8]
let p = cast[ptr uint32](addr bytes[1])
echo p[]
```

```
$ lengi misaligned.nim
lengi: error: misaligned: 4-byte read at offset 1 of global bytes of 16 bytes needs alignment 4
  at misaligned.nim(4, 6) in the top level of misaligned.nim
    4 | echo p[]
      |      ^
  allocated at misaligned.nim(2, 5)
    2 | var bytes: array[16, uint8]
      |     ^
```

An access to a block with a smaller alignment, such as a byte array, can be aligned by chance. The addresses therefore differ
between even and odd seeds, so that a wrong access at a fixed offset is aligned with one of them at most. `--many-seeds:2` is
enough to find it. Code that computes an aligned address inside a byte array is not reported.

### write-to-const

```nim
import std/syncio
var s = cstring"text"
s[0] = 'T'
echo s
```

```
$ lengi write_to_const.nim
lengi: error: write-to-const: 1-byte write to read-only constant string literal of 5 bytes
  at write_to_const.nim(3, 3) in the top level of write_to_const.nim
    3 | s[0] = 'T'
      |   ^
    inlined from std/system.nim(41, 4)
```

### uninit-use

Copying such a value is allowed. So is a comparison with `==` or `!=` if bytes that were set already differ, because the others
cannot change the result then.

The report names the variable or the heap block where the bytes come from, also after copies.
It has no such line if the value has several sources, or if the place is the one of `allocated at`.

```nim
import std/syncio
let p = cast[ptr int](alloc(sizeof(int)))
if p[] > 0: echo "positive"
dealloc p
```

```
$ lengi uninit_use.nim
lengi: error: uninit-use: a comparison uses an uninitialised value
  at uninit_use.nim(3, 4) in the top level of uninit_use.nim
    3 | if p[] > 0: echo "positive"
      |    ^
    inlined from std/system/comparisons.nim(113, 5)
  the unset bytes come from the heap block allocated at uninit_use.nim(2, 23)
    2 | let p = cast[ptr int](alloc(sizeof(int)))
      |                       ^
```

### invalid-value

The C compiler assumes that a bool is 0 or 1. Any other value can be treated as true and as false at the same time. An enum with
an invalid value matches no branch of a `case`. In an enum with holes the unused numbers are invalid too. 0 is accepted even if
the enum has no such value, because `alloc0` and `default` set it. Fields are not checked when a whole object is copied. A `set` is a plain number in
Leng and is not checked, nor is an enum declared with `importc`.

```nim
import std/syncio
type Color = enum red, green, blue
var byte = 7'u8
let color = cast[ptr Color](addr byte)
echo color[] == green
```

```
$ lengi invalid_value.nim
lengi: error: invalid-value: 1-byte read gives 7, which is not a value of Color
  at invalid_value.nim(5, 6) in the top level of invalid_value.nim
    5 | echo color[] == green
      |      ^
  allocated at invalid_value.nim(3, 5)
    3 | var byte = 7'u8
      |     ^
```

### double-free

```nim
import std/syncio
let p = alloc0(16)
dealloc p
dealloc p
```

```
$ lengi double_free.nim
lengi: error: double-free: release of released heap block of 16 bytes
  at double_free.nim(4, 1) in the top level of double_free.nim
    4 | dealloc p
      | ^
  allocated at double_free.nim(2, 9)
    2 | let p = alloc0(16)
      |         ^
  freed at double_free.nim(3, 1)
    3 | dealloc p
      | ^
```

### invalid-free

```nim
import std/syncio
var x = 1
dealloc addr x
echo x
```

```
$ lengi invalid_free.nim
lengi: error: invalid-free: release of global x of 8 bytes, which is not a heap block
  at invalid_free.nim(3, 1) in the top level of invalid_free.nim
    3 | dealloc addr x
      | ^
  allocated at invalid_free.nim(2, 5)
    2 | var x = 1
      |     ^
```

### bad-call

This kind also covers wrong use of the thread functions, such as unlocking a mutex that another thread holds or joining a
thread twice, and calls without a defined result, such as counting the leading zeros of 0.

```nim
import std/syncio
proc half(x: float): float = x / 2.0
let f = cast[proc (x: int): int {.nimcall.}](half)
echo f(8)
```

```
$ lengi bad_call.nim
lengi: error: bad-call: half: parameter 1 of the proc is a float of 8 bytes, but the call passes a value of 8 bytes
  at bad_call.nim(4, 6) in the top level of bad_call.nim
    4 | echo f(8)
      |      ^
```

### div-by-zero

By default Nimony inserts its own check for this error. lengi reports it when these checks are disabled, for example with
`-d:danger`.

```nim
import std/syncio
proc share(total, people: int): int {.noinline.} = total div people
echo share(10, 0)
```

```
$ lengi -d:danger div_by_zero.nim
lengi: error: div-by-zero: division by zero
  at div_by_zero.nim(2, 62) in share
    2 | proc share(total, people: int): int {.noinline.} = total div people
      |                                                              ^
  called from div_by_zero.nim(3, 6) in the top level of div_by_zero.nim
```

### bad-shift

```nim
import std/syncio
proc mask(bits: int): uint64 = (1'u64 shl bits) - 1'u64
echo mask(64)
```

```
$ lengi bad_shift.nim
lengi: error: bad-shift: shift of a 64 bit value by 64
  at bad_shift.nim(2, 39) in mask
    2 | proc mask(bits: int): uint64 = (1'u64 shl bits) - 1'u64
      |                                       ^
  called from bad_shift.nim(3, 6) in the top level of bad_shift.nim
```

### bad-conversion

```nim
import std/syncio
proc percent(part, whole: float): int = int(100.0 * part / whole)
echo percent(1.0, 4.0)
echo percent(0.0, 0.0)
```

```
$ lengi bad_conversion.nim
25
lengi: error: bad-conversion: conversion of nan to a signed integer of 64 bits, which cannot hold it
  at bad_conversion.nim(2, 58) in percent
    2 | proc percent(part, whole: float): int = int(100.0 * part / whole)
      |                                                          ^
  called from bad_conversion.nim(4, 6) in the top level of bad_conversion.nim
```

The fraction is cut off first, so -0.5 can be converted to `uint8` and -1.0 cannot. If the value does not fit,
C does not define the result. It then depends on the processor, and on how far the C compiler computes the value itself.

### unreachable

This error is not expected in a program compiled from Nim and would indicate a bug in the compiler. The example is a
hand-written Leng file and is run from the root folder of lengi:

```
$ lengi tests/leng/unreachable
lengi: error: unreachable: the end of a proc that must return a value
  at missing.nim(2, 1) in main
```

### step-limit

```nim
import std/syncio
var x = 1
while x != 0: x = x xor 2
echo x
```

```
$ lengi --max-steps:1000 step_limit.nim
lengi: error: step-limit: stopped after 1000 steps
  at step_limit.nim(3, 12) in the top level of step_limit.nim
    3 | while x != 0: x = x xor 2
      |            ^
    inlined from std/system/comparisons.nim(105, 10)
```

### stack-overflow

```nim
import std/syncio
proc sum(n: int): int = n + sum(n - 1)
echo sum(10)
```

```
$ lengi stack_overflow.nim
lengi: error: stack-overflow: the calls are 1200000 deep, lengi cannot run more
  at stack_overflow.nim(2, 29) in sum
    2 | proc sum(n: int): int = n + sum(n - 1)
      |                             ^
  ... 49 more calls from the same line
  ... and 1199950 more callers
```

lengi does not know the size of the real stack and does not measure the frames of the compiled program. The limit of lengi is
about a million calls. A recursion that ends before it is not reported, even if the compiled program would run out of stack.

### overlap

The order in which `copyMem` copies the bytes is not defined, so the result may be wrong. `moveMem` supports overlapping blocks.
The same holds for `strcpy`, `strcat` and similar functions of C. With `moveMem` the zero at the end has to be copied too.

```nim
import std/syncio
var line = [1, 2, 3, 4, 5]
copyMem addr line[1], addr line[0], 4 * sizeof(int)
echo line[4]
```

```
$ lengi overlap.nim
lengi: error: overlap: memcpy of 32 bytes to a place that is 8 bytes away
  at std/system/memory.nim(52, 3) in copyMem
  called from overlap.nim(3, 1) in the top level of overlap.nim
    3 | copyMem addr line[1], addr line[0], 4 * sizeof(int)
      | ^
  allocated at overlap.nim(2, 5)
    2 | var line = [1, 2, 3, 4, 5]
      |     ^
```

### data-race

Atomic operations do not race with each other. The result of a race is undefined, even if every test
passes. The report shows both accesses.

Order comes from starting and joining a thread, from locks, and from atomic operations with a release on one side and an
acquire on the other. This order is tracked, so a race is reported even if the two accesses were far apart in the run.

The allocation of a heap block and its release count as a write to all of its bytes. Another thread that gets the address without
such an order races with the allocation, even if it only reads the zeros of `alloc0`. A lock is memory as well. The calls that
lock, unlock, wait or signal count as an atomic read of it, and those that initialise or destroy it as a write. The lists that `poll`, `readv` and `writev` get are read by these functions.

```nim
{.feature: "assumeSync".}
import std / [syncio, rawthreads]
var hits = 0
var workers: array[2, RawThread]

proc count(arg: pointer) {.nimcall.} =
  for i in 1..10:
    hits = hits + 1

proc main() {.raises.} =
  for i in 0..1: create workers[i], count, nil
  for i in 0..1: join workers[i]
  echo hits

try: main()
except: discard
```

```
$ lengi data_race.nim
lengi: error: data-race: read of 8 bytes of global hits of 8 bytes races with the write by thread 1
  at data_race.nim(8, 12) in count
    8 |     hits = hits + 1
      |            ^
  called from std/rawthreads.nim(355, 5) in threadProcWrapper
  the write by thread 1 was at data_race.nim(8, 10)
    8 |     hits = hits + 1
      |          ^
  allocated at data_race.nim(3, 5)
    3 | var hits = 0
      |     ^
  in thread 2, created at data_race.nim(11, 18)
  this run had --seed:0
```

### deadlock

The report shows where each thread waits. A thread that waits for a lock which it holds itself is also reported.
A recursive mutex can be acquired again, and an error-checking one returns `EDEADLK`, so these are not reported.

```nim
{.feature: "assumeSync".}
import std / [rawthreads, locks]
var guard: Lock
var worker: RawThread

proc save(arg: pointer) {.nimcall.} =
  acquire guard
  release guard

proc main() {.raises.} =
  acquire guard
  create worker, save, nil
  join worker
  release guard

try: main()
except: discard
```

```
$ lengi deadlock.nim
lengi: error: deadlock: both threads wait
  the main thread waits for the end of thread 1
  at std/rawthreads.nim(521, 3) in join
  called from deadlock.nim(13, 3) in main
   13 |   join worker
      |   ^
  called from deadlock.nim(16, 6) in the top level of deadlock.nim
  thread 1 waits for a futex
  at std/private/syslocks.nim(256, 5) in acquireSys
  called from std/locks.nim(52, 3) in acquire
  called from deadlock.nim(7, 3) in save
    7 |   acquire guard
      |   ^
  called from std/rawthreads.nim(355, 5) in threadProcWrapper
  this run had --seed:0
```

### lock-order

Two or more threads acquire the same locks in different orders. The run did not hang, but another one can: each thread holds
one lock and waits for the next. The report shows where each thread acquired the first
lock and where it asked for the next one. Mutexes of the C library are included.

```nim
{.feature: "assumeSync".}
import std / [rawthreads, locks, os]
var account, log: Lock
var worker: RawThread

proc audit(arg: pointer) {.nimcall.} =
  acquire log
  acquire account
  release account
  release log

proc pay() =
  acquire account
  acquire log
  release log
  release account

proc main() {.raises.} =
  create worker, audit, nil
  sleep 10
  pay()
  join worker

try: main()
except: discard
```

```
$ lengi lock_order.nim
lengi: error: lock-order: threads take these locks in different orders, so another run may end in a deadlock
  at std/private/syslocks.nim(256, 5) in acquireSys
  called from std/locks.nim(52, 3) in acquire
  called from lock_order.nim(14, 3) in main
   14 |   acquire log
      |   ^
  called from lock_order.nim(24, 6) in the top level of lock_order.nim
  the main thread took global account of 24 bytes at lock_order.nim(13, 3)
   13 |   acquire account
      |   ^
  and then asked for global log of 24 bytes at lock_order.nim(14, 3)
   14 |   acquire log
      |   ^
  thread 1 took global log of 24 bytes at lock_order.nim(7, 3)
    7 |   acquire log
      |   ^
  and then asked for global account of 24 bytes at lock_order.nim(8, 3)
    8 |   acquire account
      |   ^
  this run had --seed:0
```

There is no report if the threads hold a common outer lock, if they use `tryAcquire`, or if they cannot overlap. Thread
creation, `join`, atomic variables and wake-ups are taken into account for the last case. An order that follows only from a
variable read under a lock is not recognised, so such a program can be reported although it cannot hang.

### held-lock

```nim
{.feature: "assumeSync".}
import std / [rawthreads, locks, syncio]
var guard: Lock
var worker: RawThread
var total = 0

proc add(arg: pointer) {.nimcall.} =
  acquire guard
  let n = cast[int](arg)
  if n == 0: return
  total = total + n
  release guard

proc main() {.raises.} =
  create worker, add, nil
  join worker
  echo total

try: main()
except: discard
```

```
$ lengi held_lock.nim
0
lengi: error: held-lock: thread 1 ends and still holds global guard of 24 bytes
  at std/rawthreads.nim(355, 5) in threadProcWrapper
  355 |     result = nil
      |     ^
  thread 1 took global guard of 24 bytes at held_lock.nim(8, 3)
    8 |   acquire guard
      |   ^
  allocated at held_lock.nim(3, 5)
    3 | var guard: Lock
      |     ^
  in thread 1, created at held_lock.nim(15, 3)
  this run had --seed:0
```

Mutexes and read-write locks of the C library belong to the thread that acquired them, so the report comes when this thread ends.
A lock of `std/locks` or `std/rlocks` may be released by another thread later. The report then comes at the end of the
program, and only if no thread released the lock. If another thread waits for it forever, the report is
[`deadlock`](#deadlock) and names the thread that ended with the lock. A lock whose memory was freed is not reported, and neither
is one that the main thread holds at the end of the program.

### unfinished-thread

The main thread returns while another thread runs or waits. The end of the process stops that thread at an arbitrary point, so
its work can be lost. The report shows the first such thread, where it is and where it was created.

```nim
{.feature: "assumeSync".}
import std / [rawthreads, os, syncio]
var worker: RawThread

proc save(arg: pointer) {.nimcall.} =
  sleep 100
  echo "saved"

proc main() {.raises.} =
  create worker, save, nil
  sleep 10

try: main()
except: discard
```

```
$ lengi unfinished_thread.nim
lengi: error: unfinished-thread: the main thread ended, but thread 1 still waits for the end of its sleep
  at std/os.nim(312, 3) in sleep
  called from unfinished_thread.nim(6, 3) in save
    6 |   sleep 100
      |   ^
  called from std/rawthreads.nim(355, 5) in threadProcWrapper
  in thread 1, created at unfinished_thread.nim(10, 3)
  this run had --seed:0
```

Threads that may run until the end are not reported: detached threads, and those that the standard library creates itself, such
as the thread pool behind `spawn` and asynchronous I/O. There is also no report if the program ends with `quit` or `exit`.

### leak

```nim
import std/syncio
proc work() =
  let p = cast[ptr int](alloc0(sizeof(int)))
  echo p[]
work()
```

```
$ lengi --leaks leak.nim
0
lengi: error: leak: heap block of 8 bytes is not reachable and was not freed
  allocated at leak.nim(3, 25)
    3 |   let p = cast[ptr int](alloc0(sizeof(int)))
      |                         ^
  called from leak.nim(5, 1)
```

Blocks that a module of the standard library allocates once at the start of the program are not reported.

A lost list or tree is one leak: the report is about the block that no other lost block refers to, and its message has the number
and the size of the lost blocks behind it. A block behind several reported blocks is counted only in the first of these reports.
If the same calls allocated several lost blocks, for example in a loop, the first one is reported and the message counts the others.

Reference counting never frees refs that refer to each other. Each cycle has a report of its own, even if another lost block refers
to it:

```nim
import std/syncio
type
  Node = ref object
    value: int
    other: nil Node

proc work() =
  let a = Node(value: 1)
  let b = Node(value: 2, other: a)
  a.other = b
  echo a.value + b.value

work()
```

```
$ lengi --leaks cycle.nim
3
lengi: error: leak: 2 heap blocks, 48 bytes in total, refer to each other and are not reachable
  block 4 refers to block 5
  allocated at cycle.nim(8, 15)
    8 |   let a = Node(value: 1)
      |               ^
  called from cycle.nim(13, 1)
  block 5 refers to block 4
  allocated at cycle.nim(9, 15)
    9 |   let b = Node(value: 2, other: a)
      |               ^
  called from cycle.nim(13, 1)
```

The message counts all blocks that refer to each other, directly or through others. The lines below it follow one of the shortest
ways from the first allocated block back to it, at most six blocks. `... and 1 more block` counts the blocks that are not shown,
on this way or beside it.

`a.other = nil` breaks the cycle when the objects are no longer needed. A field that only points back can be declared as
`other {.cursor.}: nil Node`. It is not counted, so another ref must keep the object alive for as long as the field is used.
`{.acyclic.}` does not break a cycle.

Nimony does not destroy the thread variables of a thread that ends. If a lost block was in such a variable, the advice names the
variable. The variable can also belong to the standard library: `getEnv` keeps a copy of the environment for each thread.

### unsupported

```nim
import std/syncio
proc work(x: int) =
  {.emit: ["(void)", x, ";"].}
work 1
```

```
$ lengi unsupported.nim
lengi: error: unsupported: emit
  at unsupported.nim(3, 11) in work
    3 |   {.emit: ["(void)", x, ";"].}
      |           ^
  called from unsupported.nim(4, 1) in the top level of unsupported.nim
```

When lengi compiles a program, the name `lengi` is defined. A part that lengi cannot run can have a second version for it:

```nim
when defined(lengi):
  proc checksum(p: ptr UncheckedArray[uint8]; n: int): uint32 = slowChecksum(p, n)
else:
  proc checksum(p: ptr UncheckedArray[uint8]; n: int): uint32 {.importc: "crc32_simd".}
```

A program that is given as a folder of Leng files needs `-d:lengi` in its own compile command.

## C headers

A program can import a struct from a C header and declare only some of its fields. If a program uses such structs, or constants
and macros of a header, lengi asks the C compiler of the build for the sizes, offsets and values before the run. The C file for
this is compiled with the same include paths, but not run. For a folder of Leng files `DIR`, lengi reads these paths from the
file `DIR.final.build.nif` next to it, which the compiler writes. They can be relative, so such a folder should be run from
where it was compiled, and the file has to be kept. Bytes that no declared field covers are checked like all others: an access
has to stay inside the block, and they have no value until something is written there. If the C compiler gives no answer, the
report is `unsupported` with the name of the struct and the message of the C compiler. Variables of a C library, macros
that stand for a string or another address, and constants with a floating-point type are not supported. Neither are structs with a
parent object, nested anonymous objects or bit fields in the declaration.

## Leaks

With `--leaks` the heap is checked when the program ends normally. All pointers are followed, starting with the global
variables, the thread variables, and the variables of the threads that still run. A block that cannot be reached is a leak. Blocks
that the start of a module of the standard library allocates are left out, because the program cannot free them.
After `quit` the variables of all procs that have not returned count too, so a block that one of them refers to is not a leak.
All leaks are reported together, the first 20 as text or all of them with `--format:json`.

## History of a block

A report about a heap block names its number. `--track:N` repeats the run and prints when this block was allocated and freed,
and every change of its reference count, each with up to nine callers. This helps when a wrong `=copy`, `=destroy` or
`GC_unref` is far away from the error. In this example `unregister` releases a reference that it does not own:

```nim
import std/syncio

type Node = ref object
  value: int

proc unregister(n: Node) =
  GC_unref n

proc main =
  let a = Node(value: 7)
  let b = a
  unregister a
  echo b.value

main()
```

The report says `see its history with --track:4`:

```
$ lengi --track:4 node.nim
lengi: block 4 allocated at node.nim(10, 15) in main
  called from node.nim(15, 1) in the top level of node.nim
lengi: block 4 references 1 -> 2 at node.nim(11, 11) in main
  called from node.nim(15, 1) in the top level of node.nim
lengi: block 4 references 2 -> 1 at node.nim(3, 11)
  called from node.nim(7, 3)
  called from node.nim(12, 3) in main
  called from node.nim(15, 1) in the top level of node.nim
lengi: block 4 freed at node.nim(3, 11) in main
  called from node.nim(15, 1) in the top level of node.nim
...
```

The third event shows the extra release in line 7. The position 3, 11 is the type, because the compiler generates the code that
counts its references. For a program with threads the same seed must be used in both runs.

### Who wrote a value

An error often shows up long after the wrong value was stored. If lengi can tell where the program read such a value from, the
report names the place: `see who wrote the value with --track:4+4`. This means the bytes at offset 4 of heap block 4.

```nim
import std/syncio

type
  State = enum idle, running, stopped
  Job = object
    id: int32
    state: State

proc load(dest: ptr Job; bytes: openArray[uint8]) =
  copyMem dest, unsafeAddr bytes[0], bytes.len

proc main =
  let job = cast[ptr Job](alloc0(sizeof(Job)))
  job.state = running
  let packet = [1'u8, 0, 0, 0, 9, 0, 0, 0]
  load job, packet
  if job.state == running: echo "running"
  dealloc job

main()
```

```
$ lengi --track:4+4 job.nim
lengi: error: invalid-value: 1-byte read gives 9, which is not a value of State
  at job.nim(17, 9) in main
   17 |   if job.state == running: echo "running"
      |         ^
  called from job.nim(20, 1) in the top level of job.nim
  allocated at job.nim(13, 27)
   13 |   let job = cast[ptr Job](alloc0(sizeof(Job)))
      |                           ^
...
lengi: block 4+4 set to 0 at job.nim(13, 27) in main
  called from job.nim(20, 1) in the top level of job.nim
lengi: block 4+4 set to 1 at job.nim(14, 6) in main
  called from job.nim(20, 1) in the top level of job.nim
lengi: block 4+4 copied from packet+4 at job.nim(10, 3)
  called from job.nim(16, 3) in main
  called from job.nim(20, 1) in the top level of job.nim
```

The last write is at the end, and up to three are shown for each block or variable. A variable
is given by its name, `--track:limit`, or with an offset in bytes, `--track:limits+8`. If several variables have this name,
each of them is shown with its position. This also works without an error in the program, for example after a failed `assert`.

Constants and variables of the standard library cannot be named, and a field needs its offset. The writes to a local variable are
counted for all calls of its proc together. A thread variable is shown for each thread. A parameter of a large type
can be passed by address. Its fields are then in the variable of the caller. The report does not name a place if the program
computed the value, or if it could come from two places.

## Costs of heap blocks

`--costs` prints a table at the end of the run. A block belongs to the innermost line outside of the standard library. The lines
are sorted by bytes. The first 20 are shown, followed by the sum of the others. With `--format:json` all of them are written as
one object of the kind `costs`.

| Column | Meaning |
|---|---|
| `blocks` | the number of heap blocks that the line allocated |
| `bytes` | the sum of their sizes |
| `copied` | the bytes that were copied into heap blocks at this line, for example by a copy of a `seq` or when a block grows |
| `unread` | the blocks that were freed without a read |

The numbers are the same in every run with the same seed and input. A `=copy` into a block that is already large enough is not
counted in `copied`. `--costs` and `--track` cannot be used together.

## Threads

The threads of a program run one at a time. A switch can happen at locks, at atomic operations, and occasionally at jumps and
calls. A thread sometimes also stands still for a while before it acquires a `Lock`. This finds errors such as a lost wake-up.
A random number generator makes these choices. It is initialised with the seed, so the same seed gives the same run as long as
everything else that the program reads is the same: input, files, random numbers, and data from sockets. An error can
therefore be reproduced:

```
lengi --many-seeds:100 prog.nim   # find a seed that fails
lengi --seed:24 prog.nim          # repeat that run
```

A run counts as failed if lengi reports an error or the exit code is not 0. The first run that failed ends the search. Only its
output is shown, or that of the last run if none failed. Changes to files are made in every run. The input is read once at the
start and passed to every run. It is empty if stdin is a terminal, or a
socket on which nothing arrives within a second.

If a program depends on more than the seed, the error may not occur again with `--seed`. The report is still that of the run
that failed.

The clock is simulated. `sleep` does not wait. When all threads sleep, the time advances to the first wake-up. After `fork` or
while a handler for a signal is installed, waits take real time, see [Limits](#limits).

## Sandbox

By default a program has access to real files. With `--sandbox` all files are read-only for it. `/tmp` and `/run` are replaced by
empty folders in memory, whose contents are lost at the end. The program has a network of its own without a connection to the
outside, and it cannot see or stop other processes. `--sandbox:FOLDER` also allows changes in one folder:

```
lengi --sandbox prog.nim
lengi --sandbox:nimcache/data prog.nim
```

The sandbox is made by [bubblewrap](https://github.com/containers/bubblewrap), so the option works only on Linux, and the
command `bwrap` must be installed. The kernel enforces the rules. They hold for every function that creates, changes, renames
or deletes files, for symbolic links, and for processes that the program starts with `fork` or `execve`. A refused call fails
with an error code, as it does for a file without write permission. If the sandbox cannot be made, the program does not run and
the exit code is 2.

Not covered:

- Reading. The program can read every file that the user can read.
- Files that are already open, for example by a redirection of stdout.
- Named pipes and Unix sockets outside `/tmp` and `/run`. A process that listens there can be reached.
- The compiler. It runs before the program and outside the sandbox, with everything that is executed at compile time.
- The use of memory, processor time, and space in `/tmp`.

## Continuous integration

`lengi test` runs every program `t*.nim` of a folder and returns an exit code other than 0 if one of them fails, so it can be
used as a step of an automated build. The following step for GitHub Actions requires a built checkout of Nimony in `nimony` and
of lengi in `lengi`:

```yaml
- name: Check memory and threads
  run: lengi/bin/lengi test --nimony:nimony/bin/nimony --leaks --many-seeds:20 tests
```

Programs that use an unsupported feature lead to exit code 103. They can be kept in a folder of their own, because folders below
the given one are not searched.

## Coding agents

lengi needs no terminal and asks no questions, so a coding agent can use it like a compiler. The following text can be copied into
the instructions of a project, for example into `AGENTS.md`:

```
After a change to code with pointers, `ref`, destructors or threads, run `lengi --leaks FILE.nim` on a program that
executes the changed code. Exit code 101 is an error, 102 a leak, 103 an unsupported feature, 2 a compile error or a wrong
option. A report on stderr begins with `lengi: error:`. Without one the exit code is that of the program itself.
lengi stops at the first error: correct it and run lengi again until there is no report.
With threads also run `lengi --leaks --many-seeds:100 FILE.nim`. `--seed:N` repeats the run that failed.
`--track:N` shows where the heap block N of a report was allocated and freed, and who called.
`lengi test tests` runs all programs tests/t*.nim, exit code 101 if one failed or leaked. `lengi --help` lists the options.
```

`--format:json` prints every report as one line, see [JSON](#json). `--sandbox` protects the real files while a program is tested
that writes to them.

## JSON

This is the report of `lengi --format:json scores.nim` for the example in the README:

```
{"kind":"use-after-free","message":"8-byte read of released heap block of 24 bytes","stack":[{"file":"scores.nim","line":7,"col":8,"proc":"main","library":false},{"file":"scores.nim","line":9,"col":1,"proc":"the top level of scores.nim","library":false},{"file":"scores.nim","line":1,"col":1,"proc":"the start of the program","library":false}],"omitted":0,"allocated":{"file":"scores.nim","line":4,"col":16,"callers":[{"file":"scores.nim","line":9,"col":1}]},"freed":{"file":"scores.nim","line":6,"col":3,"callers":[{"file":"scores.nim","line":9,"col":1}]},"block":4,"help":"a raw pointer does not keep its target alive. A seq or string may move to a new block when it grows, so take the address again after that, or keep an index."}
```

`stack` begins with the innermost call. `omitted` is the number of callers that were left out. `library` is true for code of
the standard library. If a template or an inline proc of the library was used, `inlinedFrom` is the place in the library.
`allocated` and `freed` are missing if they are not known. They have `callers`, up to two calls that led there with the innermost
first, if there are any. `block` is the number of the heap block for `--track`.
`uninit-use` has `unset` with `variable`, `file`, `line` and `col`, and `callers` if there are any: where the bytes without a value
come from. `variable` is empty for a heap block and for a value without a name. `place` is the argument for `--track` that shows
who wrote the value.

If several threads wait for each other, `stack` is empty. `threads` then has an object for each of them, with `title`, `stack`
and `omitted`. If only one thread is left, its calls are in `stack` as usual.

`lock-order` has `steps`: for each thread the lock that it held and the one that it asked for next. A step has `text`, `file`,
`line` and `col`. `held-lock` has one step, where the thread acquired the lock, and `deadlock` one for each lock with which a
thread ended. A `leak` of a cycle has `steps` too, one for each block that is shown:

```
{"text":"block 4 refers to block 5","file":"cycle.nim","line":8,"col":15,"callers":[{"file":"cycle.nim","line":13,"col":1}],"fromBlock":4,"toBlock":5}
```

The place is that of the allocation of `fromBlock`. Both numbers can be used for `--track`, as `block` in the report of a single
block. `omittedSteps` is the number of blocks of the cycle that are not shown, and is missing if there are none.

A `leak` that stands for several of the same origin has their number as `count`.

`data-race` has `conflict`, the earlier access of the other thread, with `access`, `file`, `line` and `col`.

If the program has several threads, `thread` is the number of the one with the error, `seed` is the seed of the run, and `created`
is the place where the thread was created, except for the main thread. In a process made by `fork`, `forked` is the place of
that call.

Only reports are JSON. Other messages of lengi, such as the result of `--many-seeds`, are lines that begin with `lengi:`. An
event of `--track` has further lines with `  called from` below it. All of them go to stderr too, like everything the program
itself writes there.

If the program sends its stderr somewhere else, for example in a child process whose output is captured, reports and `--track`
still go to the stderr that lengi was started with. For this lengi keeps a duplicate with a number from 1000 on. For the
program that number is a closed descriptor, but a list of `/proc/self/fd` shows it. If the stderr of lengi is a pipe, its reader
sees the end only after all processes of the program have ended, even if they have closed their stderr.

## Other tools

valgrind and the sanitizers of GCC can also be used with Nimony, because it compiles to C. The table shows which kinds of errors
each tool reports. It was checked with one small C program for each row, compiled without optimisation, and with a similar Nimony
program for lengi. The versions were valgrind 3.22.0 and GCC 13.3.0. ASan, UBSan and TSan stand for AddressSanitizer,
UndefinedBehaviorSanitizer and ThreadSanitizer.

| Error | Memcheck | Helgrind | ASan and UBSan | TSan | lengi |
|---|---|---|---|---|---|
| use after free on the heap | yes | no | yes | yes | yes |
| double free | yes | no | yes | no | yes |
| access shortly behind a heap block | yes | no | yes | no | yes |
| access behind an array on the stack or a global array | no | no | yes | no | yes |
| wrong offset that hits another live block | no | no | no | no | yes |
| wrong offset that stays inside the same block | no | no | no | no | no |
| use of an uninitialised value | yes | no | no | no | yes |
| misaligned access, invalid shift, invalid `bool` | no | no | yes | no | yes |
| data race | no | yes | no | yes | yes |
| locks taken in different orders | no | yes | no | yes | yes |
| deadlock that happens in the run | no | no | no | no | yes |
| memory leak | yes | no | yes | no | yes |

Memcheck and Helgrind are tools of valgrind and run separately. TSan cannot be combined with ASan in one program. For
uninitialised values Clang has MemorySanitizer, which was not tested.

These tools run native code. The sanitizers are much faster than lengi, and all of them can check C libraries, so they are better
suited to whole applications. valgrind needs no recompilation. lengi is intended for tests of modules with unsafe code. Its
reports use the names and lines of the Nim source, and a run with threads can be repeated with its seed.

## Limits

- Only code that runs is checked.
- Programs run much slower. A loop with 20 million multiplications takes 0.46 seconds in lengi and 0.02 seconds as a
  compiled program.
- `emit`, assembler and `dlopen` are not supported.
- Only the C functions that the standard library commonly uses and the small ones of `string.h`, `stdlib.h`, `ctype.h`,
  `time.h`, `dirent.h` and the network headers are supported. A call to any other function, such as `qsort` or `popen`, is
  reported as `unsupported`.
- Threads take turns on one processor. An error that depends on their order is found only if a seed leads to it. The same
  holds for an atomic load that sees an older value, as real processors allow.
- Two sequentially consistent fences, or two futex calls, order everything before the first and after the second, also for
  plain accesses. This is stricter than the rules of C and can hide a data race.
- Bit fields in the same byte share one flag for "has a value". If one of them is set, the others count as set to 0.
- The program has access to real files, unless `--sandbox` is used. Data written to a shared mapping reaches the
  file at `munmap`, not immediately.
- `fork` starts a real process, and a handler for a signal runs between two instructions. From then on `sleep` and other waits
  take real time. An error in a child is printed, and the exit code of the first process is 101 as well. A program that the
  child starts with a function such as `execve` or `execvp` is not checked, unless it is the same program again. `fork`
  with shared memory or a timerfd and handlers with `SA_SIGINFO` are not supported.
- `paramStr(0)` is the name of a small script in the folder of the compiled files. With it a program can start itself again, and the copy is checked as well.
- A single run can miss a misaligned access inside a byte array, because the address is aligned by chance.
  `--many-seeds:2` finds it if the offset is fixed.
- Blocks have exactly the requested size, and the addresses of freed memory are never used again. Code that depends on either
  may behave differently in the compiled program.
- A pointer computed from the addresses of two blocks, such as a relative pointer, may access any live block. A wrong
  address is reported only if it does not belong to any block.
- Rules about pointers that must not refer to the same memory are not checked.
- Only Linux on x86-64 and macOS on ARM64 are supported. On macOS `kevent` works for reading, writing and events of the program,
  but not for timers, processes, signals and changes of files.

## How it works

Nimony translates a program to an intermediate language called Leng and then to C. In Leng all destructors, moves and generics
are already resolved. lengi reads the Leng files, so the generated code is checked together with the standard library. Each proc
is translated to a list of simple instructions, which are then interpreted.

The memory is simulated. Every heap block and every variable with an address has its own address range, and each byte is marked as
initialised or not. A pointer consists of an address and the block it belongs to, and both are kept when it is copied or cast.
An access outside of the block is therefore detected even if the address belongs to another block.

## Tests

```
nimony c -r tests/run.nim
```

This command runs all test programs. `--list` selects one group and `--only` selects programs by name:

```
nimony c -r tests/run.nim --list bad --only readme_null_access
```

The programs in `bad` must produce the expected kind of error at the expected line. Those in `good` must produce no report and the
same output and exit code as the compiled program. The group `leng` has programs written in Leng, and `compiler` programs from the tests of Nimony.

The tests in `tests/unit` are programs of their own. They are started in the main folder after the build, with the path of the
compiler in the variable `NIMONY`:

```
nimony c -d:useMimalloc -r tests/unit/tmemory.nim
nimony c -d:useMimalloc -r tests/unit/treport.nim
nimony c -d:useMimalloc -r tests/unit/tcommand.nim
nimony c -d:useMimalloc -r tests/unit/tsandbox.nim
```
