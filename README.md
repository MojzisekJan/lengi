# lengi

[![tests](https://github.com/MojzisekJan/lengi/actions/workflows/tests.yml/badge.svg)](https://github.com/MojzisekJan/lengi/actions/workflows/tests.yml)

lengi finds memory errors in [Nimony](https://github.com/nim-lang/nimony) programs, and also in [programs in C](doc/guide.md#programs-in-c)
and [in Nim 2](doc/guide.md#programs-in-nim-2). It runs the program in an interpreter,
checks every memory access, and stops at the first error with the source line and the place where the memory was allocated
and freed.

A pointer remembers which allocation it belongs to, so an access that lands in another valid object is found too. The order of
the threads depends on a seed, so a run that failed can be repeated.

It is intended for testing code with `ptr`, `addr`, `cast`, `alloc` or custom `=destroy` hooks. It finds:

- use after free, double free and access out of bounds
- use of uninitialised values, and bools and enums with a value they do not have
- misaligned access and writes to constants
- calls through a proc pointer of the wrong type
- data races, deadlocks, locks that are acquired in different orders and locks that a thread never releases
- conversions of floats that do not fit into the integer type, and endless recursion
- memory leaks, with `--leaks`
- lifetime hooks such as `=destroy` and `=copy` that do not fit together, with `--hooks`
- `==`, `hash`, `<` and procs for a sort that contradict themselves, with the values that show it, with `--laws`
- contracts that are false in a run, such as `requires`, `ensures` and `assume`, with `--contracts`,
  and an `ensures` that does not notice wrong results, with `--weak-contracts`
- parameters whose location changes in another way while the call runs, with `--exclusive`
- a wrong index that leads from an array to another field of the same object, with `--array-bounds`

## Example

```nim
import std/syncio

proc main =
  var scores = @[10, 20, 30]
  let last = addr scores[2]
  scores.add 40
  echo last[]

main()
```

`last` points to the third number. There is no room for a fourth one, so `add` moves all the numbers to a new, bigger block
and frees the old one. The seq itself is fine, but `last` still points to the old block.

The compiled program may still print `30`, because nothing has used the freed memory again yet. lengi finds the error:

![lengi reports a use after free: where the memory was read, allocated and freed](doc/report.svg)

## Build

The build requires Linux on x86-64 or macOS on ARM64, a C compiler, and a built checkout of Nimony. lengi was tested with Nimony
commit 6ad2c13, and on Linux also with c50870a. A newer one may work, but its intermediate files can differ. Nimony is built
with [Nim](https://nim-lang.org/install.html):

```
git clone https://github.com/nim-lang/nimony.git
cd nimony
git checkout 6ad2c13
nim c -r src/hastur/hastur build all
```

Then lengi is built in its own folder with the path of the Nimony checkout:

```
./build.sh /path/to/nimony
```

This creates `bin/lengi`. Without an argument `build.sh` uses the folder in `NIMONY_DIR`, or the one whose `nimony` is in
`PATH`. `./build.sh --profile /path/to/nimony` builds lengi twice and tunes the second build with counts from a few test programs.
It takes several times as long, and the result was 2 to 25 % faster in five of six measured programs on Linux.

To run the example above, save it as `scores.nim`:

```
./bin/lengi --nimony:/path/to/nimony/bin/nimony scores.nim
```

lengi can also run itself. The following command takes about half a minute and ends with the error of a small test program:

```
./bin/lengi --nimony:/path/to/nimony/bin/nimony src/lengi.nim tests/leng/unreachable
```

## Use

```
lengi prog.nim                    # compile and run
lengi --leaks prog.nim            # report memory leaks too
lengi --many-seeds:100 prog.nim   # try 100 orders of the threads
lengi --seed:24 prog.nim          # repeat one of them
lengi --many-seeds:100 --shortest prog.nim   # list the few switches of the threads that an error needs
lengi --all-orders prog.nim       # try all orders of the threads of a small program
lengi --fail-allocs prog.nim      # let each allocation fail in a run of its own
lengi --sandbox prog.nim          # keep the program from changing files, only on Linux
lengi --format:json prog.nim      # reports as JSON
lengi test tests                  # run every tests/t*.nim
lengi fuzz prog.nim               # make up inputs until one fails, only on Linux
```

The compiler is taken from `--nimony:FILE`, then from the variable `NIMONY`, then from `PATH`. The exit code is 101 for an error,
102 for leaks, 103 if the program needs a feature that is not supported, and 2 if it does not compile. Otherwise it is the exit
code of the program.

`lengi test` runs the programs `t*.nim` of a folder with the same options. It prints one line for each program and shows the output
of those that fail. For a folder `tests` with the programs `tgraph.nim` and `tparser.nim`:

```
$ lengi test tests
tests/tgraph.nim: ok
tests/tparser.nim: ok
2 programs: 2 ok, 0 failed, 0 unsupported
```

## Limits

- Only code that runs is checked, so the result depends on the tests. `--coverage` prints the lines that did not run.
- Programs run much slower, a simple loop about 20 times and code with strings or tables 50 to 90 times. Before each run the
  program is compiled, the first time this takes several seconds.
- Only common C functions are supported. C files of the project are checked too, with [some exceptions](doc/guide.md#c-files).
  `emit` inside of a proc is not supported, and neither is `dlopen` of anything but the C library.
- The program has access to real files, unless `--sandbox` is used, which works only on Linux.

The [guide](doc/guide.md) has all options, an example of every kind of error, and a comparison with valgrind and the sanitizers.
Its chapter [Coding agents](doc/guide.md#coding-agents) has a text for the `AGENTS.md` of a project.

## License

MIT, the same as Nimony. See [license.txt](license.txt).
