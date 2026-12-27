## Tests of programs in C and in Nim 2. Run it in the root folder of the project, after `build.sh`. The part for Nim 2 needs
## a compiler of Nim 2 in the variable `NIM`.

import std / [syncio, os, envvars, strutils]

const
  Out = "nimcache/tcprogram.out"
  Folder = "tests/unit/programs"

{.feature: "assumeSync".}

var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tcprogram: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc lengi(args: string; lines = 100): string =
  ## The exit code and the first lines of stdout and stderr.
  result = $execShellCmd("bin/lengi " & args & " >" & Out & " 2>&1") & "\n"
  var left = lines
  try:
    for line in splitLines(readFile(Out)):
      if left == 0 or line.len == 0: break
      result.add line.replace(getEnv("PWD", "") & "/", "") & "\n"
      dec left
  except: result.add "no output"

check "several files, options and arguments",
  lengi("--leaks --c-file:" & Folder & "/c/add.c --c-option:-DEXTRA=10 " & Folder & "/c/words.c a \"b c\""),
  "3\na b c hello 12 llo\n"
check "a macro that is missing", lengi("--c-file:" & Folder & "/c/add.c " & Folder & "/c/words.c", 0), "103\n"
check "an error in C", lengi(Folder & "/c/bounds.c", 3),
  "101\nlengi: error: out-of-bounds: 4-byte write at offset 16 of heap block of 16 bytes\n" &
  "  at " & Folder & "/c/bounds.c(4, 33) in main\n" &
  "    4 |   for (int i = 0; i <= 4; i++) p[i] = i;\n"
check "C without main", lengi(Folder & "/c/add.c", 0), "2\n"
check "a folder with the name of the program", lengi(Folder & "/c/halve/halve.c"), "0\n7\n"
check "overflow checks of GCC", lengi(Folder & "/c/overflow.c"), "0\nf629fb0eddd6a8f4\n"
check "functions with float", lengi(Folder & "/c/floats.c"),
  "0\n0.7754 0.7954 0.6107 0.7586 1.2552 0.6044 1.6245 1.0138 0.5306 0.8879 0.6527 1.1232 0.8673 " &
  "0.6778 0.3222 1.2981 0.2609 2.0000 4.0000 0.7616 0.7000 -1.0000 1.7900 -0x1p+1 0x0p+0 0x1.0000000000001p+0 0x1p-1 0x1p-54\n"
check "types with a lower alignment", lengi(Folder & "/c/unaligned.c", 3),
  "101\n16 6050403 a090807 1 7\nlengi: error: out-of-bounds: 4-byte read at offset 8 of variable a of 8 bytes\n" &
  "  at " & Folder & "/c/unaligned.c(23, 11) in last\n"
check "setjmp and longjmp", lengi(Folder & "/c/jumps.c"), "0\n8984 630\nstep 11\n"
check "longjmp to a function that has returned", lengi(Folder & "/c/jumps.c x", 4),
  "101\n8984 630\nstep 11\nlengi: error: bad-call: longjmp to a function that has returned\n" &
  "  at " & Folder & "/c/jumps.c(61, 5) in main\n"
check "less used functions of the C library", lengi(Folder & "/c/library.c"), "0\n0 32 41 3\n1 0\n1:53 dst 0 CET\n3:00 dst 1 CEST\n0:53 dst 0 UTC\n1:00 dst 0 UTC\n19:53 dst 0 EST\n21:00 dst 1 EDT\nmsync 0\nOne two\n-1 1 0\nOne two\nthree\n8192 1048576 1\n000\n"
check "pointers copied in parts", lengi(Folder & "/c/bytes.c"),
  "0\n" &
  "1 2\n" &
  "1 2\n" &
  "1 2 x\n" &
  "1 2 1\n" &
  "7\n"
check "built-in functions and atomic variables", lengi(Folder & "/c/builtins.c"),
  "0\n" &
  "00010 010100\n" &
  "00011 001110\n" &
  "01100 110010\n" &
  "01-101 001110\n" &
  "10000 000001\n" &
  "1 2\n" &
  "3412 78563412 f0debc9a78563412\n" &
  "45 4950 2\n" &
  "10\n" &
  "0 first\n" &
  "7fc00000 7fc00000 7ff8000000000000\n" &
  "10 8 8 12 9 25 1 0 1 3 3 0\n" &
  "7 7 0 8 1 9 8 11 10 1 0\n" &
  "5 7 7 5 20 20 1e 11e 10e 10e 1099511627776 20 1\n"
check "atomic functions of Clang", lengi(Folder & "/c/c11.c"), "0\n3 40 3 0 4 9 4 9 14 12 15 6 7 1\n"
check "characters and texts", lengi("--c-option:-std=gnu2x " & Folder & "/c/texts.c"),
  "0\n" &
  "0708090a0b0c0d1b5c22273f00 41414132ff c5bee282acf09f988000 \n" &
  "c5be6c75c5a520e282acf09f988000 c5be00 7e01000000f6010000000000 7e013dd800de0000 7e01000000f6010000000000 \n" &
  "-1 1 382 8364 128512\n" &
  "5 7 2\n" &
  "2 abc 00 4 5 0 1 0\n" &
  "5 31 15 10 3 5\n" &
  "byq 1\n"
check "initial values", lengi("--c-option:-std=gnu2x " & Folder & "/c/initial.c"),
  "0\n" &
  "3 abc 8\n" &
  "1 0 5 6 0 9 4 9 1 one 1 three\n" &
  "1 2 3 4 5 6 0\n" &
  "0 0 7 0 0 8 9\n" &
  "4 0 4 3 4 4\n" &
  "1 0.5 44 5\n" &
  "1 2 1 2 3 0 4\n" &
  "0 50 0 0 0 0 0\n" &
  "109 3 1 1 2.5 7 5\n" &
  "4 6 0\n" &
  "5 2 8 0 2\n" &
  "0 3 4 1 0\n" &
  "s text 5\n" &
  "1 6\n" &
  "00 10 \n"
check "sockets", lengi("--c-option:-std=gnu2x " & Folder & "/c/net.c"),
  "0\n" &
  "0 0 1 4\n" &
  "0 0 0 1\n" &
  "1 127.0.0.1 5 hello\n" &
  "2 0 131\n" &
  "6 1 3 pac 1\n" &
  "-1 1 0 1 0 1 1 -1 1\n"
check "conversions and rounding", lengi("--c-option:-std=gnu2x " & Folder & "/c/numbers.c"),
  "0\n" &
  "-2 -1 1431655763 -4\n" &
  "-56 255 4464 1\n" &
  "0 1 0\n" &
  "2 -2 100 2500000000\n" &
  "-3 -2 -2 -3 -2 2\n" &
  "2 3 -2\n" &
  "5.5511151231257827e-17 0 7\n" &
  "-1.5 -0.5 -3 2\n" &
  "0.75 6 48 -0.25 -3\n" &
  "0.100000001 0.10000000149011612 0\n" &
  "-999000000000000000 18000000000000000000 1.84467e+19\n" &
  "5 6 -3 -1\n" &
  "31 40 8 63\n" &
  "-15 1 -549755813888 1\n" &
  "31 -14 0\n" &
  "1 0 5 -127\n" &
  "31 -12 1ff 42\n" &
  "1500 0x1p+0 1.234568e+04 1E-10 2 0xff +7 -0042|42   |  3.1\n"
check "rare parts of C", lengi(Folder & "/c/older.c"),
  "0\n" &
  "19 5 42\n" &
  "2 5 7 8 fixed\n" &
  "-2 1073741825 24\n" &
  "int long double text other\n" &
  "30\n" &
  "24\n" &
  "1 9 1\n" &
  "10 8 12\n" &
  "16 main\n" &
  "middle\n" &
  "ab c 100\n" &
  "4 8 7\n" &
  "3\n" &
  "0 0 0\n" &
  "wide|   abc|ab    |x 12\n"
check "locks and threads", lengi(Folder & "/c/locks.c"),
  "0\n" &
  "1 1\n" &
  "42 42\n" &
  "1\n" &
  "0 1 1048576 1\n"
check "rare calls of the C library", lengi(Folder & "/c/calls.c"),
  "0\n" &
  "err\n" &
  "2 0 0\n" &
  "0 0 640\n" &
  "7 text 5\n" &
  "1 0 1\n" &
  "-1 1\n" &
  "1 0\n"
check "destroy of a locked mutex", lengi(Folder & "/c/locks.c d", 1), "101\nlengi: error: bad-call: destroy of a locked mutex\n"
check "unlock of a read-write lock", lengi(Folder & "/c/locks.c u", 1), "101\nlengi: error: bad-call: unlock of a read-write lock that this thread does not hold\n"
check "detach", lengi(Folder & "/c/locks.c t", 1), "101\nlengi: error: bad-call: detach of a thread that was already joined or detached\n"
check "a time that is not set", lengi(Folder & "/c/locks.c n", 1), "101\nlengi: error: uninit-use: the time is not initialised\n"
check "a writer that waits for a reader", lengi(Folder & "/c/locks.c w", 1), "101\nlengi: error: deadlock: both threads wait\n"
check "a condition variable that nobody signals", lengi(Folder & "/c/locks.c c", 1), "101\nlengi: error: deadlock: the only thread waits for a condition variable\n"
check "free of a number", lengi(Folder & "/c/calls.c f", 1), "101\nlengi: error: invalid-free: release of address 4096, which is not a pointer to anything\n"
check "main is a variable", lengi(Folder & "/c/nomain.c"), "2\nlengi: no function main in the C files\n"
when not defined(macosx):
  check "iconv and dlsym", lengi(Folder & "/c/iconv.c"), "0\n1 1 4 0 3\n0 0 8: 61 00 e9 00 ac 20 21 00\n0 1\n7 1 0\n"
check "a struct that only one of two files knows", lengi("--c-file:" & Folder & "/c/unit_a.c " & Folder & "/c/unit_b.c"),
  "0\n4 8 4\n"
check "functions before and after main", lengi(Folder & "/c/around.c"), "3\n" &
  "both 10\n" &
  "first 11 1\n" &
  "second 12 5\n" &
  "main 13 0\n" &
  "1 -1\n" &
  "registered 14\n" &
  "early 15\n" &
  "late 16\n" &
  "both 17\n"
check "integers of 128 bits", lengi(Folder & "/c/wide.c"), "0\n" &
  "e6b0cc0bd3523abe\n" &
  "0 ffffffffffffffff\n" &
  "field 000000bfffffffffffffffffffffffff\n" &
  "post 000000bfffffffffffffffffffffffff\n" &
  "pre 000000c0000000000000000000000001\n" &
  "minus fffffffffffffffffffffffffffffffe\n" &
  "mixed ffffffffffffffffffffffffffffffff\n" &
  "twice fffffffffffffffffffffffffffffffc\n" &
  "real fffffff360d3632fb98b000000000000\n" &
  "choice fffffffffffffffffffffffffffffffe\n" &
  "0 0 1 4 16 32\n" &
  "many 00000000000000000000000000000007\n" &
  "2\n" &
  "global ffffffffffffffffffffffffffffe4a8\n" &
  "second 00000000000000000000000000000001\n" &
  "named 00000000000000000000000000000012\n"
when defined(linux):     # headers and functions that other systems do not have
  check "a transparent union", lengi(Folder & "/c/address.c"), "0\n0 0 127.0.0.1 1 16 -1\n"
  check "a file and a library", lengi(Folder & "/c/files.c " & Folder & "/c/files.c", 2),
    "103\n1 1 5 -1 /dev/tty 1\nlengi: error: unsupported: a call of dlopen for libresolv.so.2\n"
  check "vectors and the functions of emmintrin.h", lengi(Folder & "/c/vectors.c"), "0\n" &
    "integers c28e5510216cd0de\n" &
    "reals a208ddabc29a538a\n" &
    "5 -7 18 -15, -1 0, -4 -2, 0 127\n"
  check "features of the processor", lengi(Folder & "/c/cpuid.c"), "0\n0 0 0 0 0\n"
  check "a barrier for threads", lengi("--many-seeds:20 " & Folder & "/c/barrier.c"),
    "0\nlengi: 20 seeds without an error\n3 0 1\n"
check "a missing file", lengi(Folder & "/c/none.c"), "2\nlengi: no file " & Folder & "/c/none.c\n"
check "hooks in C", lengi("--hooks " & Folder & "/c/bounds.c"),
  "2\nlengi: --hooks, --laws, --contracts and --exclusive are for programs in Nimony\n"
check "memory orders in C", lengi("--many-seeds:20 --c-option:-DORDERED " & Folder & "/c/publish.c"),
  "0\nlengi: 20 seeds without an error\n42\n2\n"
check "memory orders in C that are too weak", lengi(Folder & "/c/publish.c", 2),
  "101\nlengi: error: data-race: read of 4 bytes of global data of 4 bytes races with the write by thread 1\n" &
  "  at " & Folder & "/c/publish.c(28, 10) in main\n"
check "a lost update in C", lengi("--lost-updates " & Folder & "/c/lost.c", 2),
  "101\nlengi: error: lost-update: " & $sizeof(clong) & "-byte write of global total of " & $sizeof(clong) &
  " bytes loses the write by thread 1, the value comes from an older one\n  at " & Folder & "/c/lost.c(13, 11) in add\n"

if getEnv("NIM", "").len > 0:
  check "an error in Nim 2", lengi("nim " & Folder & "/nim2/bounds.nim", 6),
    "101\nlengi: error: out-of-bounds: 8-byte write at offset 32 of heap block of 32 bytes\n" &
    "  at " & Folder & "/nim2/bounds.nim(5) in fill\n    5 |     b.data[i] = i\n" &
    "  called from " & Folder & "/nim2/bounds.nim(8) in main\n" &
    "  called from " & Folder & "/nim2/bounds.nim(10) in the top level of bounds.nim\n" &
    "  allocated at " & Folder & "/nim2/bounds.nim(7)\n"
  check "a race in the library of Nim 2", lengi("nim " & Folder & "/nim2/pool.nim", 3),
    "101\nlengi: error: data-race: write of 8 bytes of global readyWorker of 8 bytes races with the write by thread 1\n" &
    "  at pure/concurrency/threadpool.nim(343) in slave\n  343 | proc slave(w: ptr Worker) {.thread.} =\n"
  check "a short name in Nim 2", lengi("nim " & Folder & "/nim2/m.nim"), "0\nthe folder of its C files ends with this name\n"
  check "a global in Nim 2", lengi("nim " & Folder & "/nim2/global.nim"),
    "101\nlengi: error: out-of-bounds: 4-byte write at offset 12 of global plain of 12 bytes\n" &
    "  at " & Folder & "/nim2/global.nim(4) in fill\n    4 |   for i in 0 ..< n: p[i] = int32(i)\n" &
    "  called from " & Folder & "/nim2/global.nim(6) in the top level of global.nim\n" &
    "  help: check the index and the size that was allocated. Raw pointers and slices of them have no bounds checks.\n"
  check "tables and hashes", lengi("nim --leaks --mm:orc -d:release " & Folder & "/nim2/tables.nim"),
    "0\n5 4328536765788902069 -8347672646840470193 -3187588326247851814 3\n"
  check "programs that osproc starts", lengi("nim --leaks --mm:orc " & Folder & "/nim2/processes.nim"),
    "0\n(output: \"out\\nerr\\n\", exitCode: 3)\nthrough a pipe\n0\nvalue\n/\n"
  check "closures without captures", lengi("nim --leaks --mm:orc " & Folder & "/nim2/closures.nim"), "0\n8\n12\n6\n"
  check "lines of Nim 2 that did not run", lengi("nim --coverage " & Folder & "/nim2/lines.nim"),
    "0\nFEW\nlengi: 7 of 8 lines ran, these did not:\n  " & Folder & "/nim2/lines.nim(10)  echo \"nine\"\n"
  check "a data race in Nim 2", lengi("nim " & Folder & "/nim2/race.nim", 1),
    "101\nlengi: error: data-race: read of 8 bytes of global total of 8 bytes races with the write by thread 1\n"
  for seed in 0 .. 2:
    check "the collector of refc", lengi("nim --mm:refc --warnings:off --seed:" & $seed & " " & Folder & "/nim2/collector.nim"),
      "0\n" & "aaa-bbb-ccc-ddd-eee56\ntrue\n2754\n4/1 5/2\ninvalid integer: zz\ntrue\n"
  when not defined(macosx):
    check "std/encodings", lengi("nim --leaks --mm:orc " & Folder & "/nim2/encodings.nim"), "0\n16 příliš žluťoučký\n4\ncaught\n"
  for way in ["goto", "setjmp"]:
    check "pages of refc", lengi("nim --mm:refc --exceptions:" & way & " " & Folder & "/nim2/pages.nim"), "0\ncaught\n26 689\n"
  check "an option that nobody knows", lengi("nim --leakz " & Folder & "/nim2/race.nim", 0), "2\n"
else: echo "tcprogram: NIM is not set, no tests of Nim 2"
echo "tcprogram: ", errors, " errors"
if errors > 0: quit 1
