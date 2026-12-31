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
| [`lost-update`](#lost-update) | a thread writes a value that it computed from an old one, and another thread wrote in between, only with `--lost-updates` |
| [`unfinished-thread`](#unfinished-thread) | the program ends before a thread that it created |
| [`leak`](#leak) | at the end the program cannot reach a heap block that was not freed, only with `--leaks` |
| [`broken-hook`](#broken-hook) | the hooks `=destroy`, `=wasMoved`, `=dup`, `=copy` and `=sink` of a type do not fit together, only with `--hooks` |
| [`broken-law`](#broken-law) | `==`, `hash`, `<` or a proc that compares for a sort contradicts itself, only with `--laws` |
| [`broken-contract`](#broken-contract) | a clause of `requires`, `ensures`, `assume`, `assert` or `invariant` is false, only with `--contracts` |
| [`changed-param`](#changed-param) | while a call runs, the location of a parameter is changed without the parameter, only with `--exclusive` |
| [`no-alloc`](#no-alloc) | a proc with the pragma `noAlloc`, or a proc that it calls, allocates on the heap |
| [`panic`](#panic) | an input leads to a failed check of the program, only with `--inputs` and `lengi fuzz` |
| [`unsupported`](#unsupported) | the program needs a feature that is not implemented in lengi, this is not an error in the program |

## Options

```
lengi [options] prog.nim [args]
lengi [options] prog.c [args]
lengi nim [options] prog.nim [args]
lengi [options] DIR [args]
lengi test [options] FOLDER
lengi fuzz [options] prog.nim [args]
lengi same [options] old.nim new.nim [args]
```

A `.nim` file is compiled first. The compiled files are written to `nimcache/lengi/` in the current folder. `DIR` is a folder with the `*.c.nif`
files of a program that is already compiled, with the default allocator or with `-d:useMimalloc`. lengi does not run the code of
the allocator, each request becomes a block of its own. The name [`lengi`](#unsupported) is defined as in the first case:

```
nimony c -d:lengi --nimcache:nimcache scores.nim
lengi nimcache/c/scoif5d3u        # the folder of the main module
```

`lengi test FOLDER` runs every program `t*.nim` of the folder, without those in folders below it. Each one runs in a process of
its own with an empty input. The options apply to all of them, so `lengi test --leaks --many-seeds:20 tests` checks for leaks and
tries 20 thread orders in each program. The exit code is 0 if all programs pass and 101 if one fails. A compile error or an exit
code other than 0 also counts as a failure. The exit code is 103 if a program is not supported and all others pass, and 2 if the
folder cannot be read or has no such programs.

A program with an error that is known can say so in a comment line at its start, with the kind of the report and any words
after it:

```nim
# lengi: known use-after-free, the fix waits for the new buffer type
```

```
$ lengi test tests
tests/tbuffer.nim: known use-after-free
tests/tparser.nim: ok
2 programs: 1 ok, 1 known, 0 failed, 0 unsupported
```

Such a program does not fail and its output is not shown. It fails when the report of this kind does not come any more, so
the line has to be removed once the error is corrected. No report is hidden in a run without `test`. The line is ignored
without the option that the kind needs: `--leaks` for `leak`, `--hooks` for `broken-hook`, `--laws` for `broken-law`, `--contracts`
for `broken-contract`, `--exclusive` for `changed-param`, `--lost-updates` for `lost-update` and `--max-steps` for `step-limit`. An
error of another kind that only `--array-bounds` or one seed shows needs the same options in every run of the tests.

`lengi fuzz` makes up inputs for a program, see [Inputs](#inputs). `lengi same` compares [two versions](#two-versions) of a program.

| Option | Meaning |
|---|---|
| `-d:NAME`, `--define:NAME`, `--path:DIR` | passed to the compiler |
| `--nimony:FILE` | the compiler. Default: the variable `NIMONY`, then `nimony` in `PATH` |
| `--leaks` | report memory leaks at the end |
| `--track:N` | print the [history](#history-of-a-block) of heap block N |
| `--track:N+OFFSET`, `--track:NAME` | print [who wrote](#who-wrote-a-value) these bytes of heap block N, or this variable, last |
| `--costs` | print the [costs of the heap blocks](#costs-of-heap-blocks) by source line at the end |
| `--growth` | print the procs whose steps [grow faster than their input](#growth-of-the-steps) |
| `--budget`, `--budget:accept` | with `lengi test`: compare what the programs cost with [stored numbers](#costs-as-a-test), or store them |
| `--coverage` | print [which lines did not run](#lines-that-did-not-run), and what the program takes for granted |
| `--hooks` | [test the lifetime hooks](#lifetime-hooks) that the program defines |
| `--laws` | [test the comparisons](#comparisons) that the program defines: `==`, `hash`, `<`, `<=` and the procs given to a sort |
| `--contracts` | [test the contracts](#contracts) of the program: `requires`, `ensures`, `assume`, `assert` and `invariant` |
| `--weak-contracts` | show which wrong results [an `ensures` does not notice](#weak-contracts) |
| `--exclusive` | report changes of the [location of a parameter](#parameters-with-a-second-name) that are not made through it |
| `--lost-updates` | report an update under a lock that ignores the write of another thread, see [`lost-update`](#lost-update) |
| `--array-bounds` | report an access that goes beyond an [array in an object](#arrays-in-objects) but stays in the same block |
| `--seed:N` | use another order of the threads and other addresses, default 0 |
| `--many-seeds:N` | try the seeds 0 to N - 1, then show the first run that fails, or the last one. `--seed` is ignored |
| `--all-orders`, `--all-orders:SECONDS` | try every order of the threads that can make a difference, see [All orders](#all-orders). Default limit: 60 seconds, 0: no limit |
| `--max-switches:N` | with `--all-orders`: every order with at most N switches away from a thread that could go on |
| `--outcomes` | with `--all-orders`: do not stop at an error, show each different result once |
| `--order:TEXT` | repeat one order of `--all-orders` and list its switches |
| `--shortest`, `--shortest:SECONDS` | with `--many-seeds` or `--all-orders`: find the few [switches that an error needs](#the-switches-that-an-error-needs). Default limit: 60 seconds, 0: no limit |
| `--switches:TEXT` | with the same `--seed`: repeat the switches that `--shortest` has found |
| `--inputs:PATH` | run the program once for each file in the folder PATH, see [Inputs](#inputs) |
| `--time:N`, `--runs:N` | stop `lengi fuzz`, `--fail-allocs`, `--fail-calls` or `--weak-contracts` after N seconds, default 60, or after N runs |
| `--max-steps:N` | stop after N calls and jumps backwards, default 0: no limit |
| `--max-heap:N` | `malloc` returns nil when the program needs more than N megabytes, default 0: no limit. `-d:nimMaxHeap=N` does the same |
| `--fail-allocs`, `--fail-calls` | run the program once for each allocation or file call that can fail, see [Failing calls](#failing-calls) |
| `--fail-alloc:N`, `--fail-call:N` | one run in which allocation N or call N fails |
| `--fail-allocs-from:N`, `--fail-calls-from:N` | one run in which all of them fail from number N on |
| `--sandbox`, `--sandbox:FOLDER` | protect the real files, see [Sandbox](#sandbox) |
| `--c-file:FILE`, `--c-option:OPTION` | for a program in C: another file, or an option for the C compiler, see [C files](#c-files) |
| `--nim:FILE` | the compiler for `lengi nim`, see [Programs in Nim 2](#programs-in-nim-2) |
| `--format:json` | write every report as one JSON object on a line of stderr |
| `--color:auto`, `always`, `never` | default: colours on a terminal, unless `NO_COLOR` is set |
| `--help`, `-h` | print a list of the options |
| `--version` | print the commit of lengi and the commit of the Nimony checkout that it was built with |

| Exit code | Meaning |
|---|---|
| 101 | an error was found |
| 102 | leaks were found |
| 103 | the program needs a feature that is not supported |
| 104 | `--all-orders` found no error, but did not try all orders |
| 2 | wrong option, the program does not compile, or there is not enough memory for lengi |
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

The buffer of a `seq` or of a long `string` is often larger than its length. The room behind the last element belongs to no
element, so an access to it through a raw pointer is reported as well. This finds a pointer to an element that `pop`, `setLen`,
`shrink`, `del` or `delete` removed. The compiled program prints 30 here:

```nim
import std/syncio
var jobs = @[10, 20, 30]
let last = addr jobs[2]
discard jobs.pop()
echo last[]
```

```
$ lengi unused_capacity.nim
lengi: error: out-of-bounds: 8-byte read at offset 16 of heap block of 24 bytes. Its seq or string uses 16 bytes, the rest is unused capacity
  at unused_capacity.nim(5, 6) in the top level of unused_capacity.nim
    5 | echo last[]
      |      ^
  allocated at unused_capacity.nim(2, 5)
    2 | var jobs = @[10, 20, 30]
      |     ^
```

lengi learns the length from the stores of the standard library into it. A buffer from `newSeqOfCap` is checked after the first
`add`. In a long string the first 7 characters are always allowed, and so is the byte behind the last character, where a
`cstring` has its zero. A pointer to a removed element is not reported once a new element has taken its place.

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

This kind also covers wrong use of the thread functions, such as unlocking a mutex that another thread holds, releasing a
`Lock` that no thread holds or joining a thread twice, and calls without a defined result, such as counting the leading zeros of 0.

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
`-d:danger`. In C code the smallest integer divided by -1 is reported too, because the result does not fit and x86 processors
stop the program. In Nimony this division wraps.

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
about a million calls in the main thread and 200 000 in others, whatever stack size a thread asks for. A recursion that ends before it is not reported, even if the compiled program would run out of stack.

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
  called from lock_order.nim(14, 3)
   14 |   acquire log
      |   ^
  called from lock_order.nim(21, 3) in main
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

There is no report if the threads hold a common outer lock, also a read-write lock that one of them holds for writing, if they use `tryAcquire`, or if they cannot overlap. Thread
creation, `join`, `pthread_once`, atomic variables and wake-ups are taken into account for the last case. An order that follows only from a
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

### lost-update

Only with `--lost-updates`. Every access is under the lock here, so this is no data race. But the lock is released between the
read and the write:

```nim
{.feature: "assumeSync".}
import std / [syncio, rawthreads, locks]

var
  gate: Lock
  total = 0

proc direct() =
  acquire gate
  let old = total
  release gate
  acquire gate
  total = old + 1
  release gate

proc work(arg: pointer) {.nimcall.} =
  for k in 1..30: direct()

proc main() {.raises.} =
  initLock gate
  var a, b: RawThread
  create a, work, nil
  create b, work, nil
  join a
  join b

try: main()
except: echo "no thread"
```

```
$ lengi --lost-updates counter.nim
lengi: error: lost-update: 8-byte write of global total of 8 bytes loses the write by thread 2, the value comes from an older one
  at counter.nim(13, 9)
   13 |   total = old + 1
      |         ^
  called from counter.nim(17, 19) in work
  called from std/rawthreads.nim(355, 5) in threadProcWrapper
  the write by thread 2 was at counter.nim(13, 9)
   13 |   total = old + 1
      |         ^
  thread 1 had read the old value at counter.nim(10, 13)
   10 |   let old = total
      |             ^
  allocated at counter.nim(6, 3)
    6 |   total = 0
      |   ^
  in thread 1, created at counter.nim(22, 3)
  this run had --seed:0
  help: compute the new value while the lock is held. Or read the variable again after the lock was taken, and begin again if it has changed.
```

A report needs all of the following:

- One thread read a number or a pointer under a lock and later writes it under the same lock, which it has released in between.
- Another thread wrote it under this lock after the read. Another seed can show what this one does not.
- The new value was computed from the old one. lengi follows it through local variables, arithmetic, parameters and results
  of procs.
- The writing thread has not read the variable again since it took the lock. A program that computes without the lock, then
  looks whether the variable has changed and begins again if so, is correct.
- The place was not chosen anew. If an index or a pointer that leads to it has changed, as with the top of a stack, the
  store puts a new value there.

These cases are not found: a value that was kept in memory, for example in an object or a `seq`, on its way. A write that only
depends on a condition, such as `if old == 0`. Strings, sequences and whole objects. A lock that `wait` of a condition variable
releases. Read-write locks.

A program can lose an update on purpose, if the value is only a hint. Such a report is right, but the program needs no change.
For this reason the check has an option of its own.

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

A closure that captures the object which stores it makes such a cycle too, although no field of the program points back.
The compiler moves the captured variables of a proc into one heap block, and every closure of that proc keeps the block alive.
If a block of the cycle is one of these, the report names the proc, the variable that leads around the cycle, and the place
that holds the closure:

```nim
import std/syncio
type
  Button = ref object
    label: string
    onClick: nil proc () {.closure.}

proc makeButton(label: string): Button =
  let b = Button(label: label, onClick: nil)
  b.onClick = proc () {.closure.} =
    echo "clicked ", b.label
  result = b

proc main =
  let b = makeButton("ok")
  b.onClick()

main()
```

```
$ lengi --leaks closure.nim
clicked ok
lengi: error: leak: 2 heap blocks, 64 bytes in total, refer to each other and are not reachable
  block 4 refers to block 5
  allocated at closure.nim(8, 3)
    8 |   let b = Button(label: label, onClick: nil)
      |   ^
  called from closure.nim(14, 11)
  called from closure.nim(17, 1)
  block 5 refers to block 4
  allocated at closure.nim(8, 17)
  called from closure.nim(14, 11)
   14 |   let b = makeButton("ok")
      |           ^
  called from closure.nim(17, 1)
  block 4 holds the variables of makeButton that closures capture
  the closure at closure.nim(9, 20) captures b, and b.onClick holds this closure
    9 |   b.onClick = proc () {.closure.} =
      |                    ^
```

Block 4 has the variable `b`, and block 5 is the button. Ways to break the cycle:

- `b.onClick = nil` when the button is no longer needed.
- Capture a copy that is not counted, `let weak {.cursor.} = b`, and use `weak` in the closure. Something else must then keep the
  button alive for as long as the closure can be called.
- Capture only what the closure needs, here `let text = b.label`.
- Give the closure the object as a parameter, `proc (b: Button) {.closure.}`, and let the caller pass it.
- Declare the field as `owned`, `onClick: owned nil proc () {.closure.}`. The compiler then rejects a closure whose variables
  can be part of a cycle.

All closures of a proc share the block, so a closure also keeps the variables alive that only another closure uses. The report
then says `its variable form refers to block 5, and form.onOpen holds the closure at ..., which keeps block 4 alive`. A closure that
another closure of the same proc captures is stored in the block that it uses itself. This block is lost without any object:
the report says `its variable inner holds the closure at ..., which uses these variables too`. A nested proc that is called by
its name is not stored there. If a name of a field is not known, the report has the number of the block instead, or only the
first of the two lines. With `--mm:orc` and `--mm:yrc` the collector frees these cycles or still knows them at the end, so
lengi reports none.

Nimony does not destroy the thread variables of a thread that ends. If a lost block was in such a variable, the advice names the
variable. The variable can also belong to the standard library: `getEnv` keeps a copy of the environment for each thread.

### broken-hook

This kind is reported only with `--hooks`, see [Lifetime hooks](#lifetime-hooks). The program below prints `5` and has no error itself,
because it never assigns a value to itself. `=copy` would then read a block that it has just freed:

```nim
import std/syncio

type Number = object
  p: unchecked ptr int

proc `=destroy`(x: Number) =
  if x.p != nil: dealloc x.p

proc `=wasMoved`(x: var Number) = x.p = nil

proc newNumber(n: int): Number =
  result = Number(p: cast[unchecked ptr int](alloc(sizeof(int))))
  result.p[] = n

proc `=copy`(dest: var Number; src: Number) =
  `=destroy`(dest)
  `=wasMoved`(dest)
  if src.p != nil: dest = newNumber(src.p[])

proc main() =
  let x = newNumber(5)
  echo x.p[]

main()
```

```
$ lengi --hooks copy_self.nim
5
lengi: error: broken-hook: use-after-free: 8-byte read of released heap block of 8 bytes
  at copy_self.nim(18, 40) in =copy
   18 |   if src.p != nil: dest = newNumber(src.p[])
      |                                        ^
  the test ran =copy(x, x), =destroy(x)
  x is the value that the program destroys at copy_self.nim(21, 3)
   21 |   let x = newNumber(5)
      |   ^
  allocated at copy_self.nim(12, 46)
   12 |   result = Number(p: cast[unchecked ptr int](alloc(sizeof(int))))
      |                                              ^
  called from copy_self.nim(21, 7)
  called from copy_self.nim(24, 1)
  freed at copy_self.nim(7, 18)
    7 |   if x.p != nil: dealloc x.p
      |                  ^
  called from copy_self.nim(16, 3)
  called from copy_self.nim(6, 1)
  help: after =wasMoved(x), =destroy(x) must do nothing, and all other hooks must still work with x. A value and its copy must be independent: each is destroyed once, in any order. =copy(x, x) must keep the value.
```

The report starts with the kind of the error in the test, if there was one, and the place in the hook. The line `the test ran` has
the calls in their order, up to the end of the test. The error can be in any of them.

### broken-law

This kind is reported only with `--laws`, see [Comparisons](#comparisons). In the program below two headers are equal if they differ only in
upper and lower case, but their hashes are different. The table compares its keys one by one while it is small, so the first lookup works. With
more keys it uses the hash, and the second lookup finds nothing:

```nim
import std / [syncio, tables, hashes, strutils]

type Header = object
  name: string

func `==`(a, b: Header): bool = cmpIgnoreCase(a.name, b.name) == 0
func hash(h: Header): Hash = hash(h.name)

proc main() =
  var lengths = initTable[Header, int]()
  lengths[Header(name: "Content-Length")] = 120
  echo lengths.getOrDefault(Header(name: "content-length"), 0)
  for name in ["Host", "Accept", "Date", "Server"]: lengths[Header(name: name)] = name.len
  echo lengths.getOrDefault(Header(name: "content-length"), 0)

main()
```

```
$ lengi --laws lost_key.nim
120
lengi: error: broken-law: a == b is true, but hash(a) and hash(b) are different
  at lost_key.nim(7, 1) in hash
    7 | func hash(h: Header): Hash = hash(h.name)
      | ^
  `==` is at lost_key.nim(6, 1)
    6 | func `==`(a, b: Header): bool = cmpIgnoreCase(a.name, b.name) == 0
      | ^
  a is Header(name: "Content-Length"), compared at lost_key.nim(12, 16)
   12 |   echo lengths.getOrDefault(Header(name: "content-length"), 0)
      |                ^
  b is Header(name: "content-length"), compared at lost_key.nim(12, 16)
   12 |   echo lengths.getOrDefault(Header(name: "content-length"), 0)
      |                ^
  help: a table loses keys or stores them twice when `==` and hash contradict each other. Compute the hash only from what `==` compares, and in the same way.
```

The first line says which law is broken, and `a` and `b` are the values that break it. The place after each value is where the
program compared or hashed it. Here `hashIgnoreCase(h.name)` corrects the error.

### broken-contract

This kind is reported only with `--contracts`, see [Contracts](#contracts). The loop below is meant to print 0 and 100. The next value
does not fit into an `int8`, so it becomes -56 and the loop goes on. The iterator promises with `ensures` that its values are between
the two bounds:

```nim
import std/syncio

for i in countup(0'i8, 120'i8, 100): echo i
```

```
$ lengi --contracts steps.nim
0
100
lengi: error: broken-contract: countup breaks its ensures: a <= result and result <= b
  at steps.nim(3, 17) in the top level of steps.nim
    3 | for i in countup(0'i8, 120'i8, 100): echo i
      |                 ^
    inlined from std/system/iterators.nim(88, 5)
  a is 0
  result is -56
  b is 120
  help: the proc promises this to all callers, and the compiler removes checks in the callers because of it. Correct the proc or the clause of ensures.
```

Below the place are the values in the clause: its variables, then the values of `old` and the sides of a comparison if the program has to
compute them. A false `ensures` is an error of the proc, so the report begins there. A false `requires` is an error of the caller. The
report begins at the call and has the place of the clause at the end.

### changed-param

This kind is reported only with `--exclusive`, see [Parameters with a second name](#parameters-with-a-second-name). The program
below has no error in its use of memory. `clear` sets all counts to 0, and then `take` writes the old count minus 1 over the 0:

```nim
import std/syncio

type
  Item = object
    count: int
  Box = ref object
    items: seq[Item]

proc clear(box: Box) =
  for i in 0 ..< box.items.len: box.items[i].count = 0

proc take(item: var Item; box: Box): int =
  result = item.count
  clear box
  item.count = result - 1

proc main() =
  let box = Box(items: @[Item(count: 3), Item(count: 4)])
  echo take(box.items[0], box)
  echo box.items[0].count

main()
```

```
$ lengi --exclusive swap_in.nim
lengi: error: changed-param: this write to parameter item discards one that did not go through item
  at swap_in.nim(15, 7) in take
   15 |   item.count = result - 1
      |       ^
  called from swap_in.nim(19, 8) in main
  called from swap_in.nim(22, 1) in the top level of swap_in.nim
  the other write was at swap_in.nim(10, 45)
   10 |   for i in 0 ..< box.items.len: box.items[i].count = 0
      |                                             ^
  in the call at swap_in.nim(14, 3)
   14 |   clear box
      |   ^
  allocated at swap_in.nim(18, 24)
   18 |   let box = Box(items: @[Item(count: 3), Item(count: 4)])
      |                        ^
  help: a `var` parameter needs its location for itself until the call ends, and any other parameter keeps its value. Copy the value to a variable and pass that, or make the change through the parameter.
```

### no-alloc

```nim
import std/syncio
template noAlloc() {.pragma.}

proc record(log: var seq[int]; value: int) = log.add value

proc mix(log: var seq[int]; a, b: int): int {.noAlloc, noinline.} =
  result = a + b
  record log, result

var log = newSeqOfCap[int](1)
echo mix(log, 1, 2)
echo mix(log, 3, 4)
```

```
$ lengi no_alloc.nim
3
lengi: error: no-alloc: mix has the pragma noAlloc, but a heap block of 16 bytes is allocated
  at no_alloc.nim(4, 46) in record
    4 | proc record(log: var seq[int]; value: int) = log.add value
      |                                              ^
    inlined from std/system/seqimpl.nim(167, 39)
  called from no_alloc.nim(8, 3) in mix
  called from no_alloc.nim(12, 6) in the top level of no_alloc.nim
```

The program declares the pragma itself, in any module, with `template noAlloc() {.pragma.}`. While a proc with this pragma runs,
its thread must not take memory from the heap, neither in the proc nor in anything that it calls: `alloc`, a new `ref`, a `seq`
or string that grows, and C functions such as `malloc` and `strdup`. Freeing is allowed, and so is what other threads do. The
first allocation is reported. This is a check of the runs that lengi sees and no proof for all inputs: the first call
above fits into the reserved memory and passes.

The compiler puts small procs into their callers, and then nothing shows when such a proc runs. `{.noinline.}` prevents that.
After a run without an error lengi names the procs that it could not check, because they were inlined or never called:

```
lengi: noAlloc was not checked for never, tiny: they did not run as a proc of their own. The compiler puts a small proc into its callers, {.noinline.} prevents that
```

lengi finds the pragma in the files `*.s.nif` of the compiler, two folders above the Leng files. A folder of Leng files that was
copied without them is not checked.

### panic

This kind is reported only with `--inputs` and `lengi fuzz`, see [Inputs](#inputs). In a normal run the program prints its message
and ends with its own exit code. The first input that `fuzz` tries is empty:

```nim
import std/syncio

proc main() {.raises.} =
  let text = readAll(stdin)
  echo "starts with ", text[0]

try: main()
except: quit "cannot read"
```

```
$ lengi fuzz first_char.nim
starts with 
nimony/lib/std/system/stringimpl.nim(688, 37): i < len(s) [AssertionDefect]
lengi: error: panic: a check in the program failed
  at std/system/panics.nim(55, 39) in die
  ... 2 calls inside the standard library
  called from first_char.nim(5, 24) in main
    5 |   echo "starts with ", text[0]
      |                        ^
  called from first_char.nim(7, 6) in the top level of first_char.nim
lengi: found after 1 run in 0.0 s, 0 branches
lengi: input: "", saved as first_char-f91044bc.input
lengi: repeat with: lengi --sandbox first_char.nim < first_char-f91044bc.input
```

### unsupported

```nim
import std/syncio
proc work(x: int) =
  {.emit: "return;".}
  echo x
work 1
```

```
$ lengi unsupported.nim
lengi: error: unsupported: emit with a return
  at unsupported.nim(3, 11) in work
    3 |   {.emit: "return;".}
      |           ^
  called from unsupported.nim(5, 1) in the top level of unsupported.nim
```

When lengi compiles a program, the name `lengi` is defined. A part that lengi cannot run can have a second version for it:

```nim
when defined(lengi):
  proc checksum(p: ptr UncheckedArray[uint8]; n: int): uint32 = slowChecksum(p, n)
else:
  proc checksum(p: ptr UncheckedArray[uint8]; n: int): uint32 {.importc: "crc32_simd".}
```

A program that is given as a folder of Leng files needs `-d:lengi` in its own compile command.

Before the run, lengi checks the form of the Leng code. If a declaration has a part too many or too few, or a file is no Leng at all,
the run ends with exit code 2 and one line that names the file, the line and the column and says what is expected there. A proc is
checked at its first call, so a mistake in a proc that is never called is not found. The types of expressions are not checked.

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

## C files

lengi also runs the C code of the program itself: files that it adds with `{.compile: "helper.c".}`, `emit` outside
of the procs, `emit` inside of a proc, and inline functions of a header that a proc imports with `header`. The code is checked like Nim code, and a report
shows the line in the C file:

```c
#include <stdlib.h>
int last(int n) {
  int *list = calloc(n, sizeof(int));
  int result = list[n];
  free(list);
  return result;
}
```

```nim
import std/syncio
{.compile: "helper.c".}
proc last(n: cint): cint {.importc.}
echo last(4)
```

```
$ lengi c_file.nim
lengi: error: out-of-bounds: 4-byte read at offset 16 of heap block of 16 bytes
  at helper.c(4, 20) in last
    4 |   int result = list[n];
      |                    ^
  called from c_file.nim(4, 6) in the top level of c_file.nim
  allocated at helper.c(3, 15)
    3 |   int *list = calloc(n, sizeof(int));
      |               ^
  see its history with --track:4
  help: check the index and the size that was allocated. Raw pointers and slices of them have no bounds checks.
```

For each file lengi asks the C compiler of the build only to run the preprocessor, with the same options for include paths and
macros. The names of the files and the options come from `DIR.final.build.nif`, see [C headers](#c-headers). lengi reads C11 with the
extensions of GCC that are common in small libraries. Every function is translated when it is called first, so code that lengi cannot
read does no harm as long as it does not run. Otherwise the report is `unsupported` with the line and the construct.

What is different in C code:

- The macros for vector instructions, such as `__SSE2__`, are not defined, so a library takes its plain code. `__OPTIMIZE__`,
  `_FORTIFY_SOURCE` and `__SIZEOF_INT128__` are not defined either.
- C leaves open in which order the operands of an expression are computed. lengi goes from left to right, a compiler may
  choose another order.
- Signed overflow is no error, because Nimony compiles C files with `-fwrapv`.
- If a proc is declared with `importc` and its parameters or its result have another size than in the C file, the call is reported as
  `bad-call`. The names of the types are not compared.
- An atomic operation uses the memory order that its arguments name. Operators on `_Atomic` variables and the `__sync`
  functions are sequentially consistent.
- A struct that a C function returns stays valid until the calling function returns, and not only until the end of the statement.
  A later use of a pointer into it is not reported.
- `va_arg` and the formats of `printf` and its relatives are compared with the arguments of the call. A `bad-call` is reported if one of
  them reads a floating point number and the argument is an integer or a pointer, or the reverse, if it reads 8 bytes and the argument is an
  integer of 4 bytes, and if only one of both is a struct. The constant `0` may stand for a nil pointer. `va_arg` with `char`,
  `short`, `_Bool` or `float` is always an error, because C passes these as `int` and `double`.
- Some differences are undefined by the letter of C, but harmless on the systems that lengi supports and common in real programs. They
  are not reported: 4 bytes that are read from an argument of 8 bytes, signed against unsigned integers, and a pointer against an integer
  of 8 bytes. Arguments that the format does not use are allowed in C. The types behind pointers and those of structs are not
  compared, nor are arguments that an `importc` declaration names as parameters and not with `varargs`.
- A write to a local variable that is declared `const` is not reported, only one to a global or static constant.
- A report of an uninitialised value can be about bits that the program never uses. If code shifts an uninitialised byte into a
  larger number and masks it later, the shift is already reported.
- In a line with macros the column can be wrong, the line is right.
- `scanf` and its relatives read no `long double` on Linux, no wide characters and no arguments with a number (`%1$d`).
  `setlocale` and `newlocale` know only the locales `C` and `POSIX` and give nil for any other, so the functions for
  multibyte characters accept no byte above 127 on Linux.
- More than 64 programs that `popen` has started at the same time are reported as `unsupported`.
- Memory from `alloca` counts as a heap block that is freed at the end of the function.
- Not supported are `long double` except for constants that are converted to another type at once, decimal and complex
  numbers, vector types with other sizes than 16 bytes in calls of `immintrin.h`, inline assembly except for `cpuid`,
  functions in functions, functions with the attributes `weak`, `alias` and `cleanup`, structs with an array
  of variable length inside, arithmetic with bit fields of more than 32 bits, `sizeof` and `_Generic` of a value from a
  narrow bit field. Assembly outside of functions is ignored.
- An `emit` outside of the procs can name things of Nim between its texts. A name with `importc` or `exportc` stands for
  its C name, and the header of an `importc` is included. A proc of Nim without them can only get attributes for the C
  compiler, as in `{.emit: ["extern __typeof__(", f, ") ", f, " __attribute__((target(\"avx2\")));"].}`. lengi accepts
  `target`, `noinline`, `always_inline`, `cold`, `hot`, `flatten`, `used`, `unused`, `optimize` and other attributes
  that change only the machine code, and runs the proc as before. So it does not notice a `target` that the
  processor lacks. C code that calls such a proc or takes its address, any other attribute, and a variable or type of
  Nim without a C name are reported as `unsupported`.
- An `emit` inside of a proc runs as a C function of its own that gets the addresses of the Nim values in it. So its code
  cannot `return` from the proc, jump to a label of another `emit`, or open a brace that another `emit` closes. It is
  not preprocessed: macros, `#include` and comments are not supported there. A variable of the proc has to be a value of
  the `emit`, as in `{.emit: [x, " = 1;"].}`: the name that the compiler gives it in its C code, such as `x_0`, is not
  known. Each of these is reported as `unsupported`.
- `mmap` with `MAP_FIXED` is reported as `unsupported`, because it would replace memory that exists.
- A program always sees 4 processors, whatever the machine has, so that a thread pool has more than one worker and a run is
  the same on every machine. An error that shows only with another number of processors is not found.
- A few rules differ between C compilers. lengi follows GCC: the values of `s.bits++` and `({ s.bits; })` with a narrow bit field `bits` are of
  type `int`. With Clang they keep the type of the field.

### Programs in C

`lengi prog.c` runs a program that is written only in C. `--c-file:FILE` adds another C file, `--c-option:OPTION` passes an option such
as `-DNAME` or `-IDIR` to the preprocessor, and the variable `CC` names the C compiler, default `cc`:

```
lengi --leaks --c-file:list.c --c-option:-Iinclude main.c input.txt
```

What the list above says about C code holds here too. `--hooks`, `--laws`, `--contracts` and `--exclusive` are for Nimony only.

### Programs in Nim 2

`lengi nim prog.nim` checks a program in Nim 2. The Nim compiler writes C, and lengi runs that. A report shows the lines of the Nim files:

```nim
type Buf = object
  data: ptr UncheckedArray[int]
proc fill(b: Buf; n: int) =
  for i in 0 .. n:
    b.data[i] = i
proc main =
  let b = Buf(data: cast[ptr UncheckedArray[int]](alloc(4 * sizeof(int))))
  fill(b, 4)
  dealloc(b.data)
main()
```

```
$ lengi nim bad.nim
lengi: error: out-of-bounds: 8-byte write at offset 32 of heap block of 32 bytes
  at bad.nim(5) in fill
    5 |     b.data[i] = i
  called from bad.nim(8) in main
  called from bad.nim(10) in the top level of bad.nim
  allocated at bad.nim(7)
    7 |   let b = Buf(data: cast[ptr UncheckedArray[int]](alloc(4 * sizeof(int))))
  see its history with --track:1
  help: check the index and the size that was allocated. Raw pointers and slices of them have no bounds checks.
```

The compiler is the one that `--nim:FILE` or the variable `NIM` names, or `nim` in `PATH`. lengi passes options that it does not know to it,
so `lengi nim --leaks --mm:orc -d:release --path:src prog.nim` works. A `config.nims` of the project is read as usual.

- lengi adds `-d:useMalloc`, so that every block is an allocation of its own, and `-d:lengi`, for `when defined(lengi)`.
- There are no columns, because the C code only has the lines of the Nim files.
- C libraries that are linked to the program are not part of it. A call of one is reported as `unsupported`, and so is `dlopen` of a
  library that the system has, for example for `{.dynlib.}`. The C library itself can be opened, and `dlsym` finds the functions
  that lengi has. `std/encodings` works on Linux. C files that the program adds with `{.compile.}` are checked.
- `--mm:orc`, `--mm:arc`, `--mm:atomicArc` and `--mm:refc` work. With `--mm:refc` the memory manager of Nim gets whole pages and
  divides them itself, so lengi finds an error in a page only if it goes beyond the page, and `--leaks` knows the pages only.
  Use `--mm:orc` to find errors with memory.
- With `--mm:arc`, refs that refer to each other are reported as leaks by `--leaks`.
- Vector types work, and so do the functions of `xmmintrin.h` and `emmintrin.h` for 16 bytes, except for `_mm_rcp_ps`, `_mm_rsqrt_ps`
  and the control register. Of the newer functions only `_mm_extract_epi8`, `_mm_extract_epi32` and `_mm_extract_epi64` are
  there. `cpuid` says that the processor has none of these features, so a program that asks takes its plain version.
- `lengi DIR` takes C files that were made before, where `DIR.final.build.nif` beside the folder names them, as in `nimcache/lengi`.
- `lengi nim test FOLDER` runs the programs `t*.nim` of a folder, as `lengi test` does for Nimony.
- `--hooks`, `--laws`, `--contracts` and `--exclusive` are for Nimony only.

## Failed checks

A failed `assert`, an index out of range or a division by zero that the program checks itself ends the compiled program
with a message, but without the calls that led there. lengi adds them on stderr:

```nim
import std / [syncio, assertions]
proc share(total, people: int): int =
  assert people > 0, "nobody is there"
  total div people
proc report(people: int) = echo share(12, people)
report 3
report 0
```

```
$ lengi failed.nim
4
[Assertion Failure] nobody is there
lengi: a failed check ended the program with exit code 1
  at failed.nim(3, 22)
    3 |   assert people > 0, "nobody is there"
      |                      ^
    inlined from std/assertions.nim(34, 7)
  called from failed.nim(5, 33) in report
  called from failed.nim(7, 1) in the top level of failed.nim
```

This is not an error report, because the program found the mistake itself. The exit code and the output of the program stay as they
are. A program that ends with `quit` has no such note.

## Stopped programs

If a program does not end, Ctrl-C shows where it is. The same holds for SIGTERM, which `timeout` sends:

```nim
import std/syncio
proc collatz(n: int): int =
  result = n
  while result != 1:
    result = if result mod 2 == 0: result div 2 else: 3 * result - 1
echo collatz(4)
echo collatz(5)
```

```
$ timeout 5 lengi endless.nim
1
lengi: stopped by SIGTERM
  at endless.nim(4, 19) in collatz
    4 |   while result != 1:
      |                   ^
    inlined from std/system/comparisons.nim(105, 10)
  called from endless.nim(7, 6) in the top level of endless.nim
```

First the output that the program has kept in its buffers is written. If several threads exist, the calls of each of them
are shown. lengi then ends by the same signal, so a shell sees the exit code 130 or 143. A second signal more than half a second later
ends it at once. A program that handles or ignores the signal itself gets it as usual. With `--many-seeds` and `lengi test`
the output of the run that was stopped is shown. With `--sandbox` the signal ends the sandbox from outside, and there is no note.

## Leaks

With `--leaks` the heap is checked when the program ends normally. All pointers are followed, starting with the global
variables, the thread variables, and the variables of the threads that still run. A block that cannot be reached is a leak. Blocks
that the start of a module of the standard library allocates are left out, because the program cannot free them.
After `quit` the variables of all procs that have not returned count too, so a block that one of them refers to is not a leak.
All leaks are reported together, the first 20 as text or all of them with `--format:json`.

A program that does not end by itself, such as a server, is checked when it is stopped by Ctrl-C, by SIGTERM or by `--max-steps`.
Only the blocks that nothing refers to at that moment are reported. The variables of all procs that run count, in every thread,
also those that a proc does not read again. A block that is still referred to is not listed, because the program could free
it later. The block that was lost last can be missing for that reason.

```nim
import std/syncio
proc handle(n: int): int =
  let buffer = cast[ptr int](alloc(32))
  buffer[] = n
  result = buffer[] + 1
proc serve() =
  var n = 0
  while true: n = handle(n)
echo "start"
serve()
```

```
$ lengi --leaks --max-steps:3000 serve.nim
start
lengi: error: step-limit: stopped after 3000 steps
  at serve.nim(3, 30)
    3 |   let buffer = cast[ptr int](alloc(32))
      |                              ^
  called from serve.nim(8, 17) in serve
  called from serve.nim(10, 1) in the top level of serve.nim
lengi: error: leak: heap block of 32 bytes is not reachable and was not freed; 1476 more leaks of the same origin, 47232 bytes in total
  allocated at serve.nim(3, 30)
    3 |   let buffer = cast[ptr int](alloc(32))
      |                              ^
  called from serve.nim(8, 17)
  called from serve.nim(10, 1)
  see its history with --track:6
lengi: the program was stopped, heap blocks that something still refers to are not listed
```

The exit code is that of the stop, 101 for the step limit and 130 or 143 for a signal. There is no such check with `--all-orders`,
`--inputs` and `lengi fuzz`.

A block that is meant to live until the end can be marked with a comment:

```nim
import std/syncio
type Settings = object
  verbose: bool
  level: int
proc load(): ptr Settings =
  result = cast[ptr Settings](alloc0(sizeof(Settings)))
proc greet() =
  # lengi: intended leak, the settings are needed until the end
  let settings = load()
  if settings.level == 0: echo "hello"
greet()
```

```
$ lengi --leaks intended.nim
hello
lengi: 1 lost heap block with 16 bytes is marked as intended
```

The mark belongs on the line that allocates the block, on the line of one of the calls in the report of the leak, or in a comment
on a line of its own directly before that. Words after it are allowed, for example the reason. Blocks that can be reached
from a marked block are not reported either, and the last line counts them too. The mark has no effect on other kinds of errors.
If only marked blocks are lost, the exit code is that of the program.
lengi reads the comments from the source files. A folder of Leng files with relative paths has to be run from where it was compiled.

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

The object of a `ref` can also leak because its count is too high. In this example `unregister` forgets `GC_unref`:

```nim
import std/syncio
type
  Node = ref object
    value: int
  Loop = object
    data: nil pointer

proc register(loop: var Loop; n: Node) =
  GC_ref n
  loop.data = cast[pointer](n)

proc unregister(loop: var Loop) =
  loop.data = nil      # without GC_unref

proc main =
  var loop = Loop(data: nil)
  let node = Node(value: 7)
  register loop, node
  echo node.value
  unregister loop

main()
```

With `--leaks` the help of the report says that the object still counts 1 reference. The history ends with the calls that explain it:

```
$ lengi --track:4 register.nim
...
lengi: block 4 was not freed, the program cannot reach it any more
lengi: block 4 counts 1 reference, but it does not exist any more
lengi: 1 call of GC_ref and 0 calls of GC_unref for block 4
  GC_ref at register.nim(9, 3)
```

The calls are only shown if `GC_ref` was called more often than `GC_unref` by exactly the number that is left. Otherwise a ref
was overwritten or freed without `=destroy`, for example by `zeroMem`, or lengi could not tell where a change came from.
There is no such line while a pointer to the object exists, for example in a cycle, because a program can count one pointer
twice and release both later. After a use-after-free the history does not say which release was one too many.

If the block was not freed, the last lines show a way from a variable to it, with the offset of each reference. A cache that never
gets smaller is found that way, although nothing is lost and `--leaks` is silent. In the column `kept` of
[`--costs`](#costs-of-heap-blocks) a line stands out that allocates more and more of these blocks:

```
lengi: block 4 was not freed, it is kept by
  global cache of 16 bytes, at offset 8
  block 6+16, allocated at cache.nim(16, 20)
  block 5+16, allocated at cache.nim(16, 20)
```

Block 4 is at offset 16 of block 5, which is at offset 16 of block 6, and the variable `cache` refers to block 6. There may be
other ways, a shortest one is shown.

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
each of them is shown with its position. A parameter or the variable of a `for` loop often has no memory of its own, because the
compiler puts its value in place of the name. lengi then says that no such variable was created. This also works without an error
in the program, for example after a failed `assert`.

Constants and variables of the standard library cannot be named, and a field needs its offset. The writes to a local variable are
counted for all calls of its proc together. A thread variable is shown for each thread. A parameter of a large type
can be passed by address. Its fields are then in the variable of the caller. The report does not name a place if the program
computed the value, or if it could come from two places.

## Lines that did not run

lengi can only find errors in code that runs. `--coverage` prints at the end which lines of the program did not:

```nim
import std/syncio

proc half(n: int): int =
  if n mod 2 != 0:
    echo "odd"
    return -1
  result = n div 2

proc double(n: int): int =
  result = 2 * n

echo half(8)
```

```
$ lengi --coverage half.nim
4
lengi: 3 of 6 lines ran, these did not:
  half.nim(5-6)  echo "odd"
  half.nim(10)   double was not called
```

`lengi test --coverage tests` prints one list after all programs, with the lines that did not run in any of them. In the same way
`--many-seeds` puts all its runs together, and processes that the program makes with `fork` or by a new start of itself are part of
the run. With `--format:json` the list is one object of the kind `coverage`.

After it come two shorter lists, if there is something for them. They name what the program takes for granted, 20 lines each at most:

```
lengi: nothing tested these assumptions, see --contracts:
  cells.nim(14)  {.assume: n < 10.}
lengi: these lines with `cast`, `addr` or an index into a pointer did not run:
  cells.nim(24)  let q = addr k
```

The compiler believes an `assume` without a test. The first list is empty with `--contracts`, which tests those that run. The second one has the
lines that lengi could not check because they did not run, and where the compiler does not help either. Both are for programs in Nimony
that lengi compiles itself, and in JSON they are the lists `untested` and `unsafe`.

- A line is one that has the start of a statement. It counts as run as soon as one statement on it has run, also in only one
  instance of a generic proc. So `if n > 9: stop()` in one line counts as run when only the condition has run.
- The standard library is left out, and so are templates and macros that are not used. In Nim 2 the compiler also leaves out procs
  that are not used, in Nimony and C they are listed.
- `--coverage` cannot be used with `--weak-contracts`, `--inputs`, `--fail-allocs`, `--fail-calls`, `--hooks`, `--all-orders`, `--order` or `lengi fuzz`.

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
| `needless` | the copies of a `seq` that were not needed: the original or the copy was freed before one of them changed |
| `kept` | the blocks that were not freed at the end of the program |

The numbers are the same in every run with the same seed and input. A `=copy` into a block that is already large enough is not
counted in `copied`. `--costs` and `--track` cannot be used together.

A needless copy can often be avoided. In this program, `let` copies the item with its `values`, but the loop only reads them:

```nim
import std/syncio

type Item = object
  id: int
  values: seq[int]

proc total(items: seq[Item]): int =
  result = 0
  for i in 0 ..< items.len:
    let it = items[i]
    for v in it.values: result += v

let items = @[Item(id: 1, values: @[1, 2]), Item(id: 2, values: @[3])]
echo total(items)
```

```
$ lengi --costs items.nim
6
lengi: costs of the heap blocks by line
    blocks        bytes       copied   unread   needless   kept  line
         3          168            0        0          0      3  std/syncio.nim(1)
         3           72            0        0          0      3  items.nim(13)  let items = @[Item(id: 1, values: @[1, 2]), Item(id: 2, values: @[3])]
         2           24           24        0          2      0  items.nim(10)  let it = items[i]
         1            2            2        0          0      1  items.nim(1)  import std/syncio
         1            1            1        0          0      0  items.nim(14)  echo total(items)
        10          267           27        0          2      7  all
lengi: see who keeps the last block of items.nim(13) with --track:6
```

With `for v in items[i].values` nothing is copied. If the original is not used any more, `move` or a `sink` parameter does the
same. The column says what happened in this run: with another input the copy may be needed. It counts blocks, so a copy of
a `seq` of items with a `seq` each can be needed itself while those of the items are not. A `string` is not counted, because its
copies share one block until one of them changes.

The end of the table names a block of the line that kept the most. `--track` with this number shows [what keeps it](#history-of-a-block).

### Reference count changes

Below the table of the heap blocks, `--costs` prints how often each line raised and lowered the reference count of a `ref`
object, and the same for each proc. The lines with the most cancelled increments come first. Ten lines and five procs are
shown. With `--format:json` all of them are in the member `counts`, as `lines`, `procs` and `params`.

| Column | Meaning |
|---|---|
| `inc` | the increments of a count that ran at this line |
| `dec` | the decrements, including the one that frees the object |
| `cancel` | the increments that a decrement in the same call of the proc took back |

An increment is cancelled when a decrement of the same value follows in the same call of the proc, and the count was never
lower in between. The call then left the count as it found it, and the object would have lived as long without the pair. A
parameter is the value of the caller, so a callee that copies its parameter and a caller that then releases its variable
cancel too. The line below the table names such parameters.

```nim
import std/syncio

type
  Node = ref object
    value: int
  Tree = object
    kids: seq[Node]

proc keep(t: var Tree; n: Node) {.noinline.} =
  t.kids.add n

proc total(t: Tree): int =
  result = 0
  for i in 0 ..< t.kids.len:
    let k = t.kids[i]
    result += k.value

proc main =
  var t = Tree(kids: @[])
  for i in 0 ..< 1000:
    let n = Node(value: i)
    keep t, n
  echo total(t)

main()
```

```
$ lengi --costs tree.nim
499500
...
lengi: reference count changes by line
       inc       dec    cancel  line
      1000         0      1000  tree.nim(10)  t.kids.add n
      1000         0      1000  tree.nim(15)  let k = t.kids[i]
         0      3000         0  tree.nim(6)  Tree = object
      2000      3000      2000  all
lengi: 2000 of 2000 increments cancelled, 100 %
lengi: cancelled increments of a parameter: 1000 of `n` in keep
lengi: reference count changes by proc
       inc       dec    cancel  proc
      1000      3000      1000  main at tree.nim(18)
      1000         0      1000  keep at tree.nim(9)
```

`keep` copies `n` into the `seq`, and `main` releases its own `n` right after the call. With `n: sink Node` the reference moves
and both changes are gone. In `total`, `let k` is a second reference to an item that the `seq` keeps alive anyway.
`result += t.kids[i].value` does not count, nor does `let k {.cursor.} = t.kids[i]`. After both changes:

```
lengi: reference count changes by line
       inc       dec    cancel  line
         0      1000         0  tree.nim(6)  Tree = object
         0      1000         0  all
lengi: reference count changes by proc
       inc       dec    cancel  proc
         0      1000         0  main at tree.nim(17)
```

The 1000 decrements that are left free the objects. A decrement at the end of a scope has the position that the compiler gives
it, often the type or the first line of the block, so `dec` is seldom on the line of its increment. A proc that the compiler
inlined counts for its caller: here `total` is part of `main`.

The column says what happened in this run. With another input something else may release the object in between, and then
the pair is needed. Not every pair can be removed in the program. If the line calls a proc of the standard library, the pair
can be inside of that proc, and a temporary that the compiler makes for a call counts too. Then only the library or the
compiler can avoid it. Some pairs are not found: a reference that a proc returns and its caller releases, and a reference
that is read from memory twice. `GC_ref` and `GC_unref` never cancel. For a program that was compiled with a cycle collector,
`--mm:orc` or `--mm:yrc`, the changes are not shown.

### Costs as a test

`lengi test --budget tests` runs the programs `tests/t*.nim` as usual and also fails if one of them costs more than the file
`tests/costs.txt` allows. The file is made with `--budget:accept`:

```
$ lengi test --budget:accept tests
tests/titems.nim: ok, stored
tests/tparser.nim: ok, stored
2 programs: 2 ok, 0 failed, 0 unsupported
```

It belongs in the repository, so a change of the costs is seen in the diff of the change that causes it:

```
compiler: 0.6.5 [linux; amd64]
allowed more: blocks 0 %, bytes 0 %, copied 0 %, needless 0 %, steps 5 %

titems.nim: blocks 34, bytes 2538, copied 1377, needless 0, steps 830
  blocks 29, bytes 2360, copied 1368 | titems.nim | for i in 1 .. 20: items.add Item(id: i, values: @[i, i + 1])
  blocks 3, bytes 168 | std/syncio.nim
  steps 540 | titems.nim | proc total
```

`blocks`, `bytes`, `copied` and `needless` are the sums of the columns of `--costs`. `steps` are the calls and jumps backwards that
`--max-steps` counts. Only the line with the name of the program is compared. The lines below it are the ten source
lines with the most bytes and the five procs with the most steps. They are there for the message:

```
$ lengi test --budget tests
tests/titems.nim: costs more
  blocks 34 -> 94, bytes 2538 -> 3498, copied 1377 -> 2337, needless 0 -> 60, steps 830 -> 1190
  titems.nim(11)  let it = items[i]
                    blocks 0 -> 60, bytes 0 -> 960, copied 0 -> 960, needless 0 -> 60
  titems.nim(7)   proc total
                    steps 540 -> 900
tests/tparser.nim: ok
2 programs: 1 ok, 1 failed, 0 unsupported
```

If the change is intended, `--budget:accept` stores the new numbers and prints what has changed. A program that fails keeps its
old numbers. Without `--budget` nothing is counted and the file is not read.

- The line `allowed more` can be edited, `--budget:accept` keeps it. At first, five percent more steps are allowed and nothing more
  of the rest, because a small change of the code or of the library often changes the steps.
- A program that costs less passes. A line at the end says so, since the old numbers would allow it to get worse again.
- A program that is not in the file fails, or a new test would never get a limit.
- A program with threads repeats its numbers, because the threads take turns in the same order in every run. Numbers that
  depend on random data do not repeat. `--budget:accept` runs each program twice and writes `varies` in
  place of a number that differs. Such a number is not compared. `varies` can also be written by hand, and stays. A
  program that costs more is run a second time too, and the lower numbers count.
- Numbers that depend on the folder, a variable of the environment, the date or a file differ from machine to machine without
  a difference between two runs. `varies` has to be written by hand then.
- Another version of the compiler or of its library, or another system, can lead to other numbers. The file names the compiler that made
  it, and `lengi test` says so if a program costs more with another one. Then the numbers have to be accepted again. The allocator makes no
  difference for the blocks, since lengi replaces it, and `lengi test` always compiles with `-d:useMimalloc`.
- Another version of lengi may count the steps in another way.
- Only the first process of a program is counted.
- `--budget` cannot be used with `--seed`, `--many-seeds`, `--all-orders`, `--order`, `--switches`, `--hooks`, `--laws`, `--contracts`,
  `--exclusive`, `--costs`, `--growth`, `--track` or calls that fail. A `-d:` option can change the numbers, so it has to be the same as with `--budget:accept`.

With `--format:json` the message is one object of the kind `budget` on stderr. `costs` has the old and the new number of each count
that is above its limit, and `places` the lines.

### Growth of the steps

A proc with two nested loops is fast enough for the ten items of a test and not for the ten thousand of a user. `--growth` compares
the calls of each proc in one run and prints the procs whose steps grow clearly faster than their input:

```nim
import std/syncio

proc hasTwice(s: seq[int]): bool =
  result = false
  for i in 0 ..< s.len:
    for j in 0 ..< i:
      if s[i] == s[j]: result = true

proc joined(words: seq[string]): string =
  result = ""
  for w in words: result = result & w

for n in [5, 10, 20, 40, 60, 80, 100, 120]:
  var numbers: seq[int] = @[]
  var words: seq[string] = @[]
  for i in 0 ..< n:
    numbers.add 7 * i
    words.add "a word with number " & $i
  echo hasTwice(numbers), " ", joined(words).len
```

```
$ lengi --growth twice.nim
false 100
...
false 2530
lengi: procs whose steps grow faster than their input, of 3 procs, 2 had calls with enough different inputs
   growth    calls   small input -> steps    largest input -> steps  proc
      n^2        8            7          10           122        7140  hasTwice at twice.nim(3), called from twice.nim(19)
      n^2        8           61         172          1441       40394  joined at twice.nim(9), called from twice.nim(19)
```

`growth` is the power that fits best, in steps of one half. The next two pairs are the average of the calls with the least input, and the call
with the most. The last place is the one from which that call was made.

- The input of a call is the number of memory cells of 8 bytes that it reads and has not written itself, together with
  the procs it calls. So it is known for a list, a tree or a text without a hint. What comes from a file or a socket counts too. A
  number that is passed as an argument is not memory: for `proc primes(n: int)` nothing can be said.
- The steps are calls and jumps backwards, and one more for each cell that a copy of a block moves. That is why
  `result = result & w` in a loop is found.
- `n log n` is not printed.
- A proc is only judged if its calls have at least six clearly different inputs, the largest one at least four times the
  smallest one, and at least 1000 steps in the largest call. The first line says for how many procs this was so. A test for `--growth`
  should therefore call the code with inputs such as 10, 20, 40, 80, 160 and 320.
- If the steps of a proc come from one call of another proc in the table, only the other one is printed.
- A proc that the compiler puts into its caller counts as a part of it, `{.noinline.}` prevents that. Procs of the standard library
  are a part of their caller as well.
- The result describes this run. Sorted or repeated values can hide a growth that other values would show.
- `--growth` is for one run. It cannot be used with `lengi test`, `lengi fuzz`, `--inputs`, `--all-orders`, `--order`, `--hooks`, `--laws`,
  `--contracts`, `--exclusive`, `--budget`, `--fail-allocs` or `--fail-calls`.

With `--format:json` the table is one object of the kind `growth`. It has the pairs of input and steps as `small` and `large`.

## Lifetime hooks

A type with a custom `=destroy` follows rules that the compiler does not check. A mistake often stays hidden, because the program
never copies, moves and destroys a value in the order that shows it. `--hooks` tests other orders:

```
lengi --hooks prog.nim
```

When the program is about to destroy a value, lengi calls the hooks of its type with this value and with new variables. The calls
of each test, where `x` is the value of the program:

| Test | Rule |
|---|---|
| `=wasMoved(a)`, `=destroy(a)`, `=destroy(x)` | `=destroy` does nothing after `=wasMoved` |
| `a = =dup(x)`, then `=destroy` of both, in each order | a duplicate and its original are independent |
| `=wasMoved(b)`, `a = =dup(b)`, `=destroy` of all | `=dup` accepts a moved value |
| `=wasMoved(a)`, `=copy(a, x)`, then `=destroy` of both, in each order | a copy and its original are independent, and `=copy` accepts a moved destination |
| `=copy(x, x)`, `=destroy(x)` | `=copy` keeps the value in a self-assignment |
| `a = =dup(x)`, `=copy(a, x)`, `=destroy` of both | `=copy` releases the old value of the destination |
| `a = =dup(x)`, `=wasMoved(b)`, `=copy(a, b)`, `=destroy` of all | `=copy` accepts a moved source |
| `=wasMoved(a)`, `=sink(a, x)`, `=wasMoved(x)`, `=destroy` of both | `=sink` accepts a moved destination |
| `a = =dup(x)`, `=sink(a, x)`, `=wasMoved(x)`, `=destroy` of both | `=sink` releases the old value of the destination |

`=wasMoved(a)` stands for a variable that had the bytes of `x` before. At the end all heap blocks that the test allocated must be
freed or still in use elsewhere, and so must be the blocks of `x` that `=destroy(x)` alone frees. The first test that fails ends
the program with the report [`broken-hook`](#broken-hook).

Each test runs in a copy of the process, so the program continues as if there had been none. In a test, output of the hooks to stdout and
stderr is discarded, and `close` only notes the descriptor. A test ends without a result if a hook calls another C function
that has an effect outside of the process, if it waits for another thread, if it ends the program, or after 200000 steps. At the
end of the run lengi prints how many types and values were tested, and the reason for every type whose tests did not all come to
an end.

At most 12 values of a type are tested, the first, the second, the fourth, the eighth and so on. Three values with a
heap block or a file to release are enough. Not tested are:

- hooks of the standard library and those that the compiler generates, apart from a `=dup` made from a custom `=copy`
- types with inheritance, and types without a `=wasMoved` that can be called
- values in a program that handles signals or shares memory with other processes
- the number in a reference count: a wrong one is noticed only when it frees a block too early or never

The compiler inlines small hooks and removes those that the program never calls. With `--hooks` the compiler is therefore started
up to three times, in a folder of its own, and lengi changes its files in between so that all hooks are kept. If a folder with Leng files is
given instead of a `.nim` file, lengi tests only what is left there.

`--hooks` cannot be used with `--contracts`, `--exclusive`, `--costs`, `--growth`, `--budget`, `--coverage`, `--track`, `--inputs`,
`--all-orders`, `--order`, `lengi fuzz`, or the options that let calls fail.

## Comparisons

A table finds a key with `hash` and `==`, and a sort trusts the answers of its proc. The compiler does not check whether these
procs fit together. A mistake shows up as a lost key or a wrong order, often far from its cause and only with some values. `--laws` tests them:

```
lengi --laws prog.nim
```

| Procs | Law |
|---|---|
| `==` | `a == a` is true. `a == b` and `b == a` are the same. If `a == b` and `b == c`, then `a == c` |
| `hash` | equal values have equal hashes, and the same value has the same hash at another address |
| `<` | `a < a` is false. `a < b` and `b < a` are not both true. If `a < b` and `b < c`, then `a < c` |
| `<` in a sort or a heap | also: if neither of `a` and `b` is smaller, and neither of `b` and `c`, then neither of `a` and `c` |
| `<=` | `a <= a` is true. If `a <= b` and `b <= c`, then `a <= c` |
| `cmp` and the procs given to a sort | `cmp(a, b)` and `cmp(b, a)` have opposite signs or are both 0. Below 0 and equal both carry over from `a`, `b` and `b`, `c` to `a`, `c` |

The first broken law ends the program with the report [`broken-law`](#broken-law). lengi takes the values from the program: it keeps a
copy of some of those that the program compares or hashes, and calls the procs with all pairs of them. This happens after 6
different values of a type, then after 16, up to six times, and at the end of the program. The program itself may never compare the two or
three values of the report with each other, but each of them did occur.

The tests run in a copy of the process, so they change nothing in the program, and output of the procs is discarded. A test ends
without a result if a proc calls a C function that has an effect outside of the process, if it fails or ends the program with these
values, if a second call gives another answer, or after 5 million steps. At the end of the run lengi prints how many procs and values were
tested, and the reasons for the tests without a result.

Tested are the procs that the program defines with the names `==`, `hash`, `<` and `<=`, those whose names begin with `cmp` or `compare`,
and all procs that `std/algorithm` or `std/heapqueue` calls. The two parameters must have the same type. A proc that is not used for a
sort and never gives a number below 0 is left out, because it may count differences. Not tested are:

- comparisons of the library, such as those of numbers and strings, and those that the compiler generates. They count only together with
  an own `==` or `hash` of the same type, as when a type has a `hash` of its own and the `==` of the compiler
- values with a float that is not a number: it is not equal to itself by definition
- values of more than 16 KB or 200 heap blocks, and those with a pointer to a variable
- procs that use a seq, a string or an object in a global variable, if they get less than 6 values: such a variable can be empty at the
  end of the program
- whether `<` and `==` agree. An order by priority alone is fine

An `==` that allows a small difference between floats breaks the law of three values: 0.0 is close to 0.07 and 0.07 to 0.14, but 0.0 may
not be close to 0.14. If that is intended, give the proc another name, such as `isClose`.

The compiler inlines small procs. With `--laws` it is therefore started twice, in a folder of its own, and lengi changes its files in
between so that these procs stay. If a folder with Leng files is given instead of a `.nim` file, lengi tests only the calls that are
left there, and it needs the files `*.s.nif` two folders above.

`--laws` cannot be used with `--contracts`, `--exclusive`, `--costs`, `--growth`, `--budget`, `--track`, `--inputs`, `--all-orders`,
`--order`, `lengi fuzz`, or the options that let calls fail.

## Contracts

The compiler proves a part of the contracts. It takes the rest for granted: every `assume`, what `{.feature: "externalProofs".}` leaves to other
tools, and contracts of C functions. It removes checks because of them, so a false clause can lead to a wrong access somewhere else.
`--contracts` tests the clauses with the values of the run:

```
lengi --contracts prog.nim
```

| Clause | When it is tested |
|---|---|
| `requires` | before each call, at the start of the loop for an iterator |
| `ensures` | after each call that returns, for an iterator before each `yield` |
| `assume`, `assert`, `invariant` as a statement | where it is |

The first false clause ends the program with the report [`broken-contract`](#broken-contract). At the end of the run lengi prints how many procs
with contracts were tested, and which clauses were not.

A few rules:

- `old(x)` is the value before the call. In `ensures` a `var` or `out` parameter has its value after the call. All other parameters cannot
  change in the proc
- a call that ends with an error has no result, so `ensures` is not tested for it. `defer` and `finally` run before the test
- a clause is a part of the program. If it calls a proc that writes a file or changes a variable, this happens. A clause without an end
  is stopped by `--max-steps`
- calls in a clause are not tested themselves, so a clause can use the proc that it belongs to
- the contracts of the standard library are tested in the calls that the program makes. Its calls of itself are not

Not tested are:

- a clause that has statements or calls a proc with a `var` parameter. The end of the run lists them
- procs of the standard library that the program calls through a variable, and iterators there that are not generic
- the contracts of an anonymous proc
- calls that do not happen in the run

For the tests the compiler is started twice, in a folder of its own, and lengi writes them into its files in between. A program needs more
time with them, above all in loops over a seq, because `s[i]` has a contract too. If the compiler fails on the changed files, lengi
compiles the program without the tests and says so.

`--contracts` cannot be used with `--hooks`, `--laws`, `--exclusive`, `--costs`, `--growth`, `--budget`, `--track`, or the options that let
calls fail, such as `--fail-allocs`. It works with `lengi fuzz` and `--inputs`, which look for an input that breaks a contract, and with
`lengi same`, where a contract that only one version breaks is a difference.

### Weak contracts

An `ensures` can be true and still say little. `--weak-contracts` runs the program again and again. In each run one proc with an `ensures`
returns a wrong result at every call, and lengi shows the wrong results that nothing noticed:

```nim
import std/syncio
{.feature: "externalProofs".}

proc largest(s: seq[int]): int {.requires: s.len > 0, ensures: result >= s[0].} =
  result = s[0]
  for x in items(s):
    if x > result: result = x

echo largest(@[3, 9, 4])
```

```
$ lengi --weak-contracts largest.nim
9
lengi: no `ensures` and no later error noticed these wrong results:
  largest at largest.nim(4, 55): one less, s[0]
lengi: tried 3 wrong results: 1 noticed by `ensures`, 0 by a later error, 2 not noticed, 0 without a difference
```

`largest` may return the first element, or 8 instead of 9. An `assert` or a test that compares the result would notice it.

| Type | Wrong results |
|---|---|
| numbers, `char`, enums, `string` | the first value of the type, such as `0` or `""` |
| `bool` | `false` and `true` |
| integers | one less |
| all of these, and a seq of them | each parameter of the same type, and the first element of a parameter that is a seq or an openArray of it |
| `var` parameters of these types | the value before the call |

A wrong result counts as noticed if an `ensures` is false, if lengi reports an error, or if the program ends with another exit code or does not
end. It is without a difference if the proc gives the same value in all calls of the run anyway. Procs that the run does not call are not tried, and
neither are iterators and procs of the standard library. The output of the first run is shown, that of the others is not. The exit code is that of
the first run.

`--runs:N` limits the number of runs, default 1000, and `--time:N` the seconds, default 60. The option includes `--contracts`. In addition to
what is said there, it cannot be used with `lengi test`, `lengi fuzz`, `--inputs`, `--many-seeds`, `--coverage`, `--all-orders`, `--order` or `--switches`.

## Parameters with a second name

The compiler rejects `take(b.item, b)` if `b` is an object, because the first argument is a part of the second one. If the
program reaches the location through a `ref`, a `ptr`, a global variable or a closure, the compiler accepts the call. `--exclusive`
looks at such calls while the program runs:

```
lengi --exclusive prog.nim
```

A report needs two steps, both while the call runs. First a byte of the location gets another value, and the write does not go
through the parameter or a pointer made from it. Then one of these happens to the same byte:

| Parameter | Use after the change |
|---|---|
| `var` or `out` | the proc reads the byte through the parameter |
| `var` or `out` | the proc writes it through the parameter, and has read it before the change but not after it |
| any other, if it is large and the compiler passes a pointer | the proc reads it. Nimony assumes that such a parameter keeps its value |

The language does not forbid the first two. The program can be right if the author expects the change, so look at the report
before changing the code.

Not reported are:

- a read of the location without the parameter while the parameter has a new value there
- a change to the same value, a change of other bytes, and a change after the last use
- a change by another thread, which is a [`data-race`](#data-race) unless a lock protects it
- parameters of the standard library, also of its generic procs, and locations larger than 64 KB
- `var` parameters of hooks, the procs whose names start with `=`
- a change between two calls if a `var` parameter is passed on whole: both calls count as one use of the same parameter
- a call that the compiler has inlined
- any change if pointers lead from the location back to the same block or variable, directly or through other blocks. An
  example is a list whose last node points to the list object. The proc may have found the pointer through the parameter
- a write through a pointer that an earlier call made from its own parameter and kept

The compiler inlines small procs. With `--exclusive` it is therefore started twice, in a folder of its own, and lengi changes its files in
between so that procs with such parameters stay calls. The folder with the Leng files alone does not say which parameters are `var`.
If it is given instead of a `.nim` file, it must still be in the folder where the compiler made it, and calls that are
inlined there are missed. If the compiler fails on the changed files, lengi compiles the program without the change and says so.

`--exclusive` cannot be used with `--hooks`, `--laws`, `--contracts`, `--costs`, `--growth`, `--budget`, `--track`, `--inputs`,
`--all-orders`, `--order` or `lengi fuzz`.

## Arrays in objects

A wrong index can lead from an array to the next field of the same object. The access stays in the block, so lengi does not
report it by default. `--array-bounds` finds it:

```nim
import std/syncio
type Settings = object
  name: array[4, char]
  level: int32
var s = Settings(name: ['a', 'b', 'c', 'd'], level: 1)
let p = cast[ptr UncheckedArray[char]](addr s.name[0])
p[4] = 'e'
echo s.level
```

```
$ lengi --array-bounds next_field.nim
lengi: error: out-of-bounds: 1-byte write at offset 4 of array name of 4 bytes in global s of 8 bytes
  at next_field.nim(7, 3) in the top level of next_field.nim
    7 | p[4] = 'e'
      |   ^
    inlined from std/system.nim(43, 4)
  allocated at next_field.nim(5, 5)
    5 | var s = Settings(name: ['a', 'b', 'c', 'd'], level: 1)
      |     ^
```

A pointer that the program makes from an array in an object, or from an element of it, remembers where the array begins and ends.
In a [C file](#c-files) this is also the pointer that the name of such an array turns into. The pointer keeps these bounds when it
is stored, passed to a proc or cast to an integer. It may point anywhere, only an access outside of the array is an error.

These accesses are allowed, because correct programs make them:

- after a cast to a pointer to an object that does not fit into the array from there. This is how a program gets from a field to
  the object around it
- a load or store of any size at the start of the array
- a copy, fill or comparison that begins at the start of the array and ends with the object or the block, such as
  `zeroMem(addr x.a, sizeof(x))`
- an array of at most one element at the end of an object, and an array at the end of a heap block that is larger than the object.
  Both stand for an array whose length is not known to the compiler
- a union: a pointer to an array in it may use all of its fields that share memory

An array of arrays counts as one array. The end of a row is not checked, because much code walks through all rows with one
pointer. A pointer to a field that is not an array has no bounds, and a difference of two pointers loses them.

The option works together with all others. Most programs take up to a fifth more time with it, a loop that does nothing but use
such pointers three times as much.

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

### Weak memory orders

A processor and the C compiler may move accesses, so a thread can see an old value of an atomic variable after another thread
has stored a new one. lengi keeps the last 16 stores of each atomic variable, and the seed chooses

- which of them a load gives, among those that the memory order allows,
- whether a store, an update such as `atomicFetchAdd` or a compare-exchange takes a place before stores that are already there.
  Then two threads can each have the last word on another variable, although neither order of their stores explains that. An
  update never gets between another update and the store that it has read,
- whether a compare-exchange sees an older value and fails for that reason,
- whether `atomicCompareExchangeWeak` fails without a reason. One in eight does.

All memory orders are supported, for the operations and for fences: relaxed, acquire, release, both, and sequentially consistent.
`moConsume` counts as acquire. The rules are those of C++20. Only updates continue the sequence that an acquire can use to see the work
before an older release, a later relaxed store of the same thread ends it.

```nim
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var
  number = 7
  message: nil ptr int
  ready: bool

proc send(arg: pointer) {.nimcall.} =
  atomicStore message, addr number, moRelaxed
  atomicStore ready, true, moRelaxed        # needs moRelease

proc receive(arg: pointer) {.nimcall.} =
  if atomicLoad(ready, moRelaxed):          # needs moAcquire
    echo cast[ptr int](atomicLoad(message, moRelaxed))[]
```

With some seeds `receive` sees `ready` and still the old `message`, and lengi reports a `null-access`. On x86-64 the compiled
program can work for years and then fail on ARM.

Every result that lengi shows is allowed in C++20. These allowed results do not appear:

- A load never gives a value that is stored later. So two threads that each load what the other one stores afterwards cannot
  both see the new value. ARM processors can do that.
- Values that are more than 15 stores old.
- With more than 32 sequentially consistent operations since the last fence, the older ones count as before all new ones, in
  the order in which they ran. The same holds for all but the last 32 sequentially consistent fences.
- All sequentially consistent operations have one order, and here it also agrees with every order that comes from acquire and
  release. C++20 allows rare exceptions, which exist on POWER processors.
- A variable that is accessed with different sizes loses its history. An acquire of some of its bytes still sees the work
  before the release that stored them.
- Two futex calls order everything before the first and after the second, as the kernel does.
- With seeds, a sequentially consistent operation sees every store that was made before a time in which all threads waited or
  slept. So a flag that is set during a `sleep` of another thread is seen after it. `--all-orders` has no such limit.

A wait for a condition variable never ends without a reason, although POSIX allows it. So lengi does not find an `if` around
the wait where a `while` is needed, unless another thread takes the condition away first.

In C11 and C17 a later relaxed store of the same thread also continues that sequence, C++20 has dropped this rule. lengi follows
C++20 for C files too, so a program that relies on the old rule gets a `data-race` report.

A fence with sequential consistency does not make plain accesses safe. Two threads need a load that sees a store for that,
so a program that relies on two such fences alone gets a `data-race` report.

### All orders

Seeds find an error only by luck. `--all-orders` tries every order in which the threads can meet. It is for small programs
and does not replace `--many-seeds`: in a larger one the search can reach its time limit before it comes to an error that a
seed finds at once. So try some seeds first.

```
$ lengi --all-orders cond.nim
lengi: all 16 orders of the threads were tried without an error
```

`all` in the last line means that no order gives an error, within the limits below and for the same input. If the search was
cut off, the line begins with `NOT all orders were tried` and the exit code is 104. An order that fails ends the search. It is
repeated with the option that the first line names. The text belongs to this program, this input and this version of lengi.

Orders that differ only in steps that do not affect each other are the same order. Steps that count are atomic operations,
locks, condition variables, futexes and the start and end of threads. Ordinary reads and writes do not count, because two
that conflict without a lock between them are a data race, and every order shows that. The following results are tried as
well: older values of atomic loads and the other choices of [weak memory orders](#weak-memory-orders), which thread a
signal wakes, the end of a `sleep` or of a wait with a time limit at any moment, and one failure without a reason of each weak compare-exchange in the code. So two accesses that only a `sleep`
keeps apart are reported as a data race, also if no seed shows it. A thread that waits in a loop and changes nothing stands
still until a value that it has read changes. `acquire` and `release` of a `Lock` are one step each. How the library
implements them is not checked.

Not covered are

- processors that move a load behind a later store of the same thread,
- a wait for a condition variable or a futex that ends without a reason. Only the end of a time limit is tried,
- values that are more than 15 stores old, and those left out after 32 sequentially consistent operations or fences, see
  [Weak memory orders](#weak-memory-orders). The output says so if that happened,
- other data from files, sockets, the clock or a random number generator. The output names what the program used,
- what threads of the library, such as those of the thread pool, do after the end of the program,
- behaviour that depends on the numeric value of an address,
- more than 64 threads or 20000 choices in one order, and orders that take more than 20 million steps, unless `--max-steps`
  is given. The search then counts as cut off.

`--all-orders` cannot be combined with `--many-seeds`, `--max-heap`, `--inputs` or `--costs`. `--order` accepts `--costs`.
In JSON reports the field `order` has the text for `--order`. `fork`, other programs and handlers for signals are not
supported in this mode. Changes to files are made in every order. With `lengi test` a program counts as failed if not all
orders were tried.

A program whose threads wait in a loop for files or sockets, as the channels of the library do, has no last order. The
search is then always cut off. An order also does not end while a thread loops without any of the steps that count, for
example in `while true: cpuRelax()`. Seeds find errors in such a program, this search does not.

The number of orders grows quickly with the number of steps, so use it with two or three threads that do a few steps each. If
that is still too much, `--max-switches:2` tries all orders with at most two switches away from a thread that could go on. It
is no proof for the other orders, and the output names the limit. With a limit no order is
left out as equal to another one, so it can take longer than the search without a limit.

### The switches that an error needs

A run that fails can have thousands of switches between threads, and most of them have nothing to do with the error.
`--shortest` leaves out as many as it can and lists the others:

```nim
{.feature: "assumeSync".}
import std / [syncio, rawthreads, atomics]

var total: int

proc count(arg: pointer) {.nimcall.} =
  for _ in 1..60:
    let old = atomicLoad(total)
    atomicStore total, old + 1

proc main() {.raises.} =
  var a, b: RawThread
  create a, count, nil
  create b, count, nil
  join a
  join b
  if total != 120: quit "an update is lost"

try: main()
except: echo "no thread"
```

```
$ lengi --many-seeds:100 --shortest count.nim
lengi: seed 0 fails
lengi: the error needs 1 choice of 28, repeat with --seed:0 --switches:1.23a2
an update is lost
lengi: the order of the threads, choices have a number:
       the main thread waits at count.nim(15, 3), thread 1 goes on
    1. thread 1 stops before count.nim(9, 17), thread 2 goes on
         atomicStore total, old + 1
       thread 2 has ended, thread 1 goes on
       thread 1 has ended, the main thread goes on
```

`--shortest` cannot be used with `--outcomes`.

Without a choice a thread runs until it waits, ends or calls `cpuRelax` or `sched_yield`, then the next one goes on. A load
gives the newest value, and a weak compare-exchange does not fail without a reason. The lines with a number are the places where
the run has to leave this course. The other lines are switches that happen by themselves. They are left out if there are more
than 40.

The run that failed is repeated with all of its choices, then with fewer of them as long as the same error comes at the same
place. A run with an exit code other than 0 needs the same exit code. At the end no single choice can be left out. Another way
to the error with fewer choices is still possible. If several ways are found, switches are preferred to old values.

The search ends after 1000 runs or 60 seconds, and then the first line says `or fewer`. If the time is long enough, the result
is the same each time. `--switches` belongs to this program, this input, this seed and this version of lengi. It works together
with `--costs`, `--track` and `--leaks`. After `--all-orders` the option is `--order`.

If a program depends on something else, such as real time or data from a socket, the same choices may not lead to the error again.
Then lengi says so and shows the first report.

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
or deletes files, for symbolic links, and for processes that the program starts with `fork`, `execve` or `posix_spawn`. A refused
call fails with an error code, as it does for a file without write permission. If the sandbox cannot be made, the program does not run and
the exit code is 2.

Not covered:

- Reading. The program can read every file that the user can read.
- Files that are already open, for example by a redirection of stdin or stdout. Even one that was opened only for reading can be
  changed, because `/proc/self/fd` opens it again with the rights of the user.
- Named pipes and Unix sockets outside `/tmp` and `/run`. A process that listens there can be reached.
- The compiler. It runs before the program and outside the sandbox, with everything that is executed at compile time.
- The use of memory, processor time, and space in `/tmp`.

The folder of `--sandbox:FOLDER` should contain neither the source nor `nimcache`. A program that can change them also changes
what the next start of lengi compiles and runs outside the sandbox. lengi does not use a cache with links in it, it names the link
and ends with exit code 2.

`lengi DIR` calls the C compiler with the command in `DIR.final.build.nif`, the file beside the folder. So DIR needs the same trust
as a program that is started without a sandbox.

## Inputs

A parser is only checked as far as its input leads. `lengi fuzz` makes up inputs for a program until one of them causes a
report. The program reads the input from stdin. This one replaces `%41` by `A`:

```nim
import std / syncio

proc digit(c: char): int =
  case c
  of '0'..'9': ord(c) - ord('0')
  of 'A'..'F': ord(c) - ord('A') + 10
  else: 0

proc decoded(p: ptr UncheckedArray[char]; len: int): string =
  ## Replaces %41 by A.
  result = ""
  var i = 0
  while i < len:
    if p[i] == '%':
      result.add chr((digit(p[i + 1]) * 16 + digit(p[i + 2])) and 255)
      i += 3
    else:
      result.add p[i]
      i += 1

proc main() {.raises.} =
  let text = readAll(stdin)
  let p = cast[ptr UncheckedArray[char]](alloc(text.len))
  for i in 0 ..< text.len: p[i] = text[i]
  echo decoded(p, text.len)
  dealloc p

try: main()
except: quit "cannot read"
```

```
$ lengi fuzz decode.nim
lengi: error: out-of-bounds: 1-byte read at offset 2 of heap block of 2 bytes
  at decode.nim(15, 52)
   15 |       result.add chr((digit(p[i + 1]) * 16 + digit(p[i + 2])) and 255)
      |                                                    ^
  called from decode.nim(25, 8) in main
  called from decode.nim(28, 6) in the top level of decode.nim
  allocated at decode.nim(23, 42)
   23 |   let p = cast[ptr UncheckedArray[char]](alloc(text.len))
      |                                          ^
lengi: found after 18 runs in 0.0 s, 126 branches
lengi: input: "%0", saved as decode-e2a5e82c.input
lengi: repeat with: lengi --sandbox decode.nim < decode-e2a5e82c.input
```

lengi makes the failing input as short as it can within another 60 seconds and saves it in the current folder. The last line runs the
program with this input. Without an error the search ends after 60 seconds with exit code 0. `--time:N` and `--runs:N` set
another limit.

If the program reads a file, the argument `@@` stands for its name:

```
lengi fuzz prog.nim @@
```

Good examples help the search a lot, because it changes them instead of starting with nothing. `--inputs:PATH` names a file or a
folder with examples, small ones are best:

```
lengi fuzz --inputs:examples prog.nim
```

Without `fuzz`, `--inputs` makes up nothing and runs the program once for each file. Saved inputs can be checked again
that way after a correction. An error that several files cause at the same place is shown once:

```
$ lengi --inputs:examples decode.nim
examples/percent: error
lengi: error: out-of-bounds: 1-byte read at offset 5 of heap block of 5 bytes
  at decode.nim(15, 52)
   15 |       result.add chr((digit(p[i + 1]) * 16 + digit(p[i + 2])) and 255)
      |                                                    ^
  called from decode.nim(25, 8) in main
  called from decode.nim(28, 6) in the top level of decode.nim
  allocated at decode.nim(23, 42)
   23 |   let p = cast[ptr UncheckedArray[char]](alloc(text.len))
      |                                          ^
lengi: repeat with: lengi decode.nim < examples/percent
3 inputs: 2 ok, 1 failed, 0 unsupported, 1 different report
```

The exit code is 101 if an input fails, 103 if one needs an unsupported feature and no other fails, and 0 otherwise.

In both modes a failed check of the program itself is an error of the kind [`panic`](#panic): a wrong index, a failed assertion, a
conversion that does not fit. A program that rejects its input with `quit 1` or an exception that it handles has not failed.

An input that takes a new branch is kept and changed further. The search also uses the values that the program has compared, so
it finds words such as a keyword without an example. The same `--seed`, examples and `--runs` lead to the same inputs in the
same order.

The following limits apply:

- Both modes are supported only on Linux.
- `lengi fuzz` runs the program in the [sandbox](#sandbox). If `bwrap` is missing, it says so and the program can
  change real files. `--inputs` without `fuzz` uses the sandbox only with `--sandbox`.
- An input has at most 4096 bytes. In the search, the program may make 5 million calls and jumps backwards and use 1024 MB
  of memory, unless `--max-steps` or `--max-heap` is given. The limits are part of the saved command if they caused the error.
- With `@@` the name is one like `/dev/fd/5`. A program that looks at the file extension rejects it.
- An error that needs several exact words and numbers in one input can be missed. In a small HTTP reader, two errors behind the
  method `POST` and the header `Transfer-Encoding` were not found within a minute, from an example that has neither.
- While a program waits, for example for a network connection, the search waits too. A run that still waits at the end of the
  time is stopped, and its input is shown.
- The start of the program up to the first call that others can notice, such as reading or writing, runs only once. Every run
  goes on from there.

## Two versions

After a change that should only make a program faster, `lengi same` looks for an input for which the old and the new version do not
do the same:

```
$ lengi same old.nim new.nim
lengi: the outputs differ in line 1
  old.nim  "2"
  new.nim  "1"
lengi: found after 39 runs in 0.1 s, 148 branches
lengi: input: ",", saved as new-2dac1cd6.input
lengi: repeat with: lengi same --runs:1 --sandbox old.nim new.nim < new-2dac1cd6.input
```

Both programs get the same arguments and the same input. The first input is the stdin of lengi, unless that is a
terminal or empty. The files of `--inputs:PATH` follow, and then inputs that are made up as by [`lengi fuzz`](#inputs), with the
same limits. An input is changed further if it leads one of the two programs to something new. The first input that shows a difference is made as
short as possible and saved.

A difference is another text on stdout, another exit code, or an error, a leak or a failed check that lengi reports for only one of them. Two reports of the
same kind are no difference, even at different places. The exit code of lengi is 101 if there is a difference, and 0 otherwise.

- `lengi same --runs:1 old.nim new.nim < example` compares only this input. The options `--time:N`, `--runs:N`, `--inputs:PATH` and `--seed:N`
  and the argument `@@` mean the same as for `lengi fuzz`.
- If neither program reads stdin, the search ends after a few inputs.
- stderr is not compared, nor are files that the programs write. In the sandbox the files are gone afterwards.
- The new version may take ten times as many steps as the old one before it counts as an endless loop.
- A program whose output depends on random numbers cannot be compared. lengi notices that when the old version writes
  something else in a second run with the input that was found.
- Two versions of one proc can be compared with a small program for each, which reads values from stdin, calls the proc and
  prints the result.
- An option such as `-d:NAME` holds for both programs. Two programs that need different options can be compiled before, and
  `lengi same` gets the folders with their Leng files.
- Programs in C work too, and with `lengi nim same` programs in Nim 2.
- Linux only.

## Failing calls

The code for a full memory or a broken file rarely runs in a test, so its errors stay. `--fail-allocs` runs the
program many times and lets one allocation return nil in each run. This program frees both blocks at the end, but
not on the way out for the second allocation:

```nim
import std / syncio

proc sum(n: int): int =
  let a = cast[ptr UncheckedArray[int]](alloc(n * sizeof(int)))
  if a == nil: return -1
  let b = cast[ptr UncheckedArray[int]](alloc(n * sizeof(int)))
  if b == nil: return -1
  result = 0
  for i in 0 ..< n:
    a[i] = i
    b[i] = i
    result += a[i] + b[i]
  dealloc b
  dealloc a

var total = 0
for n in 1 .. 5: total += sum(n)
echo total
```

```
$ lengi --leaks --fail-allocs sum.nim
40
lengi: error: leak: heap block of 8 bytes is not reachable and was not freed
  allocated at sum.nim(4, 41)
    4 |   let a = cast[ptr UncheckedArray[int]](alloc(n * sizeof(int)))
      |                                         ^
  called from sum.nim(17, 27)
  see its history with --track:4
  help: the program cannot reach this block any more. Free it on every way out, or let a ref, seq or =destroy hook own it.
lengi: allocation 2 returned nil at sum.nim(6, 41), called from sum.nim(17, 27)
lengi: repeat with: lengi --fail-alloc:2 --leaks sum.nim
lengi: 12 allocations at 4 places, 12 runs with a failure: 8 ok, 4 failed, 0 unsupported, 1 different report
```

The first run fails nothing. Its output and exit code are shown, and it counts the allocations. A place is an
allocation with its call stack, up to 24 calls deep. Of each place the first and the last allocation are tried,
first alone and then together with all allocations after it, as when the memory stays full,
so the ten allocations in `sum`, which are at two places, make eight runs. A run fails if lengi reports something.
Each different report
is shown once, followed by the allocation that returned nil and the command for that run alone. The exit code of a
run does not count: a program may well end with 1 when it has no memory. The exit code of the search is 101 for an
error, 102 if there were only leaks, 103 if a run needs a feature that is not supported and no other fails, and
otherwise the one of the first run.

`--fail-calls` does the same for calls that the system can refuse: `open`, `read`, `pread`, `readv`, `write`,
`pwrite`, `writev`, `fsync`, `ftruncate`, `socket`, `connect`, `accept`, `accept4`, `send`, `sendto`, `sendmsg`, `recv` and
`recvfrom`. The call is not made, returns -1 and sets `errno`: `EMFILE` for a call that opens something, `EIO` for
reads, `ENOSPC` for writes, `EPIPE` for sends, `ECONNRESET` for `recv` and `ECONNREFUSED` for `connect`. Both
options can be given together.

| Option | Meaning |
|---|---|
| `--fail-alloc:N`, `--fail-call:N` | one run in which allocation N or call N fails |
| `--fail-allocs-from:N`, `--fail-calls-from:N` | one run in which all of them fail from number N on, as when the memory stays full |
| `--runs:N` | at most N runs with a failure, default 1000 |
| `--time:N` | start no new run after N seconds, default 60 |

What a failed allocation leads to is decided by the program and the library: `alloc` returns nil, a `seq` keeps its
old contents, a string becomes the marker that `isOom` recognises, and `new` ends the program or raises
`OutOfMemError` in a proc with `.raises`. So these runs also test the code after an error that is raised.

The following limits apply:

- Allocations whose place is in the standard library itself are not counted and never fail: those of the start of
  its modules and those of its own threads. An allocation that the library makes for a call of the program counts.
- Reads and writes of stdin, stdout and stderr never fail.
- Only the first process is counted, not one that the program makes with `fork`.
- The numbers belong to this program, this input and this seed. With threads, other seeds have other numbers.
- A program can wait in a loop for memory or for a file. A run with a failure is stopped with `step-limit` after
  ten times the steps of the first run and a million more, unless `--max-steps` is given. A run that waits longer
  than ten times the first run and five seconds more is stopped too, and the report says where each thread waits.
- Changes to files are made in every run. The input is read once and passed to every run.
- Of a place with many calls only the first and the last fail. An error that only the fifth of ten calls shows is
  missed.
- The options cannot be combined with `--many-seeds`, `--all-orders`, `--order`, `--hooks`, `--laws`, `--contracts`, `--inputs`, `--costs`,
  `--track` or `fuzz`.
- The standard library does not check every allocation of its own, so a program that uses `std/json` or opens a
  file gets reports whose place is in the library.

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
For code that reads input also run `lengi fuzz FILE.nim`. It saves an input that fails and prints the command for it.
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
the standard library. `proc` is missing for a call that the compiler put inline. If a template or an inline proc of the library
was used, `inlinedFrom` is the place in the library.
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

If a block of the cycle holds the variables that closures captured, the report has `closure`:

```
"closure":{"block":4,"owner":"makeButton","variable":"b","target":5,"holderBlock":5,"holder":"b.onClick","proc":"an anonymous proc","captures":true,"file":"closure.nim","line":9,"col":20}
```

`block` is that block and `owner` the proc whose variables it has. `variable` refers to the block `target`. `holderBlock` has the
closure, `holder` names the place in it and is empty if it is not known, `file`, `line` and `col` are where the closure is
written. `captures` says whether the code of this closure uses the variable. The fields from `variable` on, or from
`holderBlock` on, are missing if they were not found.

A `leak` that stands for several of the same origin has their number as `count`.

`broken-hook` has `order`, the calls of the test, and `value`, the place where the program destroys `x`, with `file`, `line` and
`col`. The compiler gives the end of a block the position of its start. If the variable with the value is declared on another
line, `declared` has that place.

`broken-law` has the proc in `stack` and its values in `steps`, each with the place where the program compared or hashed it. For
`==` and `hash` that do not fit together the first step is the place of `==`.

`lost-update` has `conflict`, the write that is lost, and in `steps` where the thread had read the old value.

`data-race` has `conflict`, the earlier access of the other thread, with `access`, `file`, `line` and `col`. `changed-param` has it for the
write that did not go through the parameter, if its place is known, and `steps` for the calls that led there.

`broken-contract` has `values`, a list of texts such as `x is 5`.

If the program has several threads, `thread` is the number of the one with the error, `seed` is the seed of the run, and `created`
is the place where the thread was created, except for the main thread. With `--all-orders`, `order` is the text for `--order`, and
with `--switches`, `switches` is the text of that option. In a process made by `fork`, `forked` is the place of that call.

The results of four options are objects with a `kind` as well, although they are no errors:

- `costs`, of `--costs`, has the sums `blocks`, `bytes`, `copied`, `unread`, `needless`, `unknown` and `kept`, and
  `lastKept`, the number of the last block that was kept. `lines` has the same for each `file` and `line`, `counts` the changes of reference
  counts.
- `growth`, of `--growth`, has `checked` and `enough`, the numbers of procs and of those with enough different inputs, and `procs`. Each has
  `proc`, `file`, `line`, `power`, `calls`, `small`, `large`, and the place of the call as `caller` and `callerLine`.
- `coverage`, of `--coverage`, has `lines` and `ran`, the numbers of lines, and the lists `missed`, `untested` and `unsafe`. An entry of
  `missed` has `file`, `first`, `last` and `uncalled`, the name of a proc that was never called or null. One of the other two has `file`
  and `line`.
- `budget`, of `--budget`, has `program`, `costs` with the old and the new number of each count above its limit, and `places`. Each place has
  `file`, `line`, `text` and `costs`.

Ten other messages are objects too. They have `note` instead of `kind`, because they are no errors:

- `failed-check` and `stopped` have `message`, `stack`, `omitted`, and `threads`, `thread`, `seed`, `created` and `forked` as above.
- `switches`, after a run with `--shortest`, `--switches` or `--order`, has `steps`. Each has `text`, `chosen`, which is false for
  a switch that happened by itself, and `file`, `line` and `col` if the place is known. `waits` is the number of the latter.
- `intended-leaks` has the number of `blocks` and their `bytes`.
- `leaks-at-stop` follows the leaks of a program that was stopped: blocks that are still referred to are not listed.
- `no-alloc-unchecked` has `procs`, the names of the procs with the pragma `noAlloc` that did not run as procs of their own.
- `hooks`, the end of a run with `--hooks`, has `types`. Each has `type`, the name, `tests`, the number of tested values, `useful`,
  the number of those with a heap block or a file to release, and `skipped`, why a test did not end, or an empty text.
- `laws`, the end of a run with `--laws`, has `tests`. Each has `procs`, their names, `type`, `values`, the number of tested values,
  and `skipped` as above.
- `contracts`, the end of a run with `--contracts`, has `procs`, the number of tested procs, and `skipped`, the clauses that were not tested.
  Each has `file`, `line` and `reason`.
- `weak-contracts` has `missed`, the wrong results that were not noticed, each with `proc`, `result`, `file` and `line`, and the numbers `tried`,
  `ensures`, `failed`, `same` and `left`: noticed by `ensures`, noticed by a later error, without a difference, not tried.

All other messages of lengi, such as the result of `--many-seeds`, are lines that begin with `lengi:`. An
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
| wrong offset that stays inside the same block | no | no | no | no | with `--array-bounds`, if it leaves an array |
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

- Only code that runs is checked, see [Lines that did not run](#lines-that-did-not-run).
- Programs run much slower. A loop with 20 million multiplications takes 0.46 seconds in lengi and 0.02 seconds as a
  compiled program.
- Assembler and `dlopen` of anything but the C library are not supported. [C files](#c-files) of the program and `emit` are, with the exceptions
  named there.
- Only the C functions that the standard library commonly uses and the small ones of `string.h`, `stdlib.h`, `ctype.h`,
  `time.h`, `dirent.h` and the network headers are supported, also `scanf`, `getline`, `getopt_long`, `asprintf`, `popen` and
  `mbstowcs`. A call to any other function, such as `wordexp`, is reported as `unsupported`.
- Threads take turns on one processor. An error that depends on their order is found only if a seed leads to it, unless
  `--all-orders` can try them all. The same
  holds for an atomic load that sees an older value, see [Weak memory orders](#weak-memory-orders).
- Two futex calls order everything before the first and after the second, also for plain accesses. This can hide a data race.
- A read from a socket counts as if it could see everything that was written to any socket before. This can hide a data race.
  Each pipe and file is treated on its own, except on macOS.
- Memory that belongs to the C library, such as the result of `localtime` and `gmtime`, is left out of the search for data races.
  Two threads that call `localtime` at the same time are not reported.
- Bit fields in the same byte share one flag for "has a value". If one of them is set, the others count as set to 0. An
  uninitialised value that is stored in one of them later is not found.
- The program has access to real files, unless `--sandbox` is used. Data written to a shared mapping reaches the
  file at `munmap` or `msync`, not immediately, and replaces what a `FILE`, another process or another mapping has written there.
  A shared mapping sees `write`, `writev`, `pwrite` and `ftruncate` of the program at once, but not the writes of a `FILE`.
- A mapping can be longer than its file. An access to a page behind the end of the file is reported as `out-of-bounds`, where the
  system ends the program with SIGBUS. If the file gets shorter after `mmap`, such an access gives zeros.
- `fork` starts a real process, and a handler for a signal runs between two instructions. From then on `sleep` and other waits
  take real time. An error in a child is printed, and the exit code of the first process is 101 as well. A program that the
  child starts with a function such as `execve` or `execvp` is not checked, unless it is the same program again. The same
  holds for `posix_spawn`. `fork` and `posix_spawn` with shared memory or a timerfd, the scheduler attributes of `posix_spawn`
  and handlers with `SA_SIGINFO` are not supported.
- A read through a `FILE`, for example of a pipe that was opened with `fdopen`, stops all threads of the program until it ends.
- `paramStr(0)` is the name of a small script in the folder of the compiled files. With it a program can start itself again, and the copy is checked as well.
- A single run can miss a misaligned access inside a byte array, because the address is aligned by chance.
  `--many-seeds:2` finds it if the offset is fixed.
- Blocks have exactly the requested size, and the addresses of freed memory are never used again. Code that depends on either
  may behave differently in the compiled program.
- A pointer computed from the addresses of two blocks, such as a relative pointer, may access any live block. A wrong
  address is reported only if it does not belong to any block.
- An access that leaves an array but stays in the same block is reported only with `--array-bounds`.
- Rules about pointers that must not refer to the same memory are not checked, apart from [parameters](#parameters-with-a-second-name).
- Only Linux on x86-64 and macOS on ARM64 are supported. On macOS `kevent` works for reading, writing and events of the program,
  but not for timers, processes, signals and changes of files.

## How it works

Nimony translates a program to an intermediate language called Leng and then to C. In Leng all destructors, moves and generics
are already resolved. lengi reads the Leng files, so the generated code is checked together with the standard library. Each proc
is translated to a list of simple instructions, which are then interpreted.

The memory is simulated. Every heap block and every variable with an address has its own address range, and each byte is marked as
initialised or not. A pointer consists of an address and the block it belongs to, and both are kept when it is copied or cast.
An access outside of the block is therefore detected even if the address belongs to another block.

C code takes the same way. The C compiler only runs the preprocessor. lengi reads the result itself and translates each function to Leng
when it is called first. So there is one interpreter and one memory for both languages, and a block that Nim code allocates is
still checked when C code uses it. Programs in Nim 2 are run this way too, because their compiler writes C. See [C files](#c-files)
for what is supported.

The C library is not interpreted from its source. lengi has its own version of the common functions, which checks the memory and
the arguments. Some of them are written in C and are translated like the C files of the program. Functions such as `sin` are computed by
the C library of the system, so the results are the same as in the compiled program. A call of any other function without source
code is reported as `unsupported`, because lengi does not run machine code.

## Tests

```
nimony c -r tests/run.nim
```

This command runs all test programs. `--list` selects one group and `--only` selects programs by name:

```
nimony c -r tests/run.nim --list bad --only readme_null_access
```

The programs in `bad` must produce the expected kind of error at the expected line. Those in `good` must produce no report and the
same output and exit code as the compiled program, also with `--leaks`. The compiled program must end with 0, unless a line `# exit: 7` at
the start names another code. The messages of lengi are compared with the file `NAME.report` beside the program. After a change of the
messages or for a new program, `--accept` writes these files:

```
nimony c -r tests/run.nim --accept --only new_program
```

The group `leng` has programs written in Leng, and `compiler` programs from the tests of Nimony.

The tests in `tests/unit` are programs of their own. They are started in the main folder after the build, with the path of the
compiler in the variable `NIMONY`:

```
nimony c -d:useMimalloc -r tests/unit/tmemory.nim
nimony c -d:useMimalloc -r tests/unit/treport.nim
nimony c -d:useMimalloc -r tests/unit/tguide.nim
nimony c -d:useMimalloc -r tests/unit/tcommand.nim
nimony c -d:useMimalloc -r tests/unit/tcache.nim
nimony c -d:useMimalloc -r tests/unit/tcoverage.nim
nimony c -d:useMimalloc -r tests/unit/tbudget.nim
nimony c -d:useMimalloc -r tests/unit/tgrowth.nim
nimony c -d:useMimalloc -r tests/unit/tsame.nim
nimony c -d:useMimalloc -r tests/unit/tcontracts.nim
nimony c -d:useMimalloc -r tests/unit/tarithmetic.nim
nimony c -d:useMimalloc -r tests/unit/tcprogram.nim
nimony c -d:useMimalloc -r tests/unit/torders.nim
nimony c -d:useMimalloc -r tests/unit/tmodel.nim
nimony c -d:useMimalloc -r tests/unit/tshortest.nim
nimony c -d:useMimalloc -r tests/unit/tsandbox.nim
nimony c -d:useMimalloc -r tests/unit/tlimits.nim
nimony c -d:useMimalloc -r tests/unit/tinputs.nim
nimony c -d:useMimalloc -r tests/unit/tgen.nim
nimony c -d:useMimalloc -r tests/unit/tseeds.nim
nimony c -d:useMimalloc -r tests/unit/tlayout.nim nimcache/tlayout-files
nimony c -d:useMimalloc -r tests/unit/tmodules.nim nimcache/tmodules-files
```

`tlayout.nim` and `tmodules.nim` need a folder for their files. Folders with the Leng and C files of programs can follow. A test that needs
a compiler of Nim 2 or the sandbox is left out with a message if there is none. With the variable `LENGI_ALL_TESTS` it fails instead.

`tcprogram.nim` tests programs in C, and programs in Nim 2 if the variable `NIM` has the path of its compiler.
`tgrowth.nim` and `tsame.nim` have a test in Nim 2 for that case too.
