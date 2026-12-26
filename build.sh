#!/bin/sh
# Builds bin/lengi. Needs a built checkout of Nimony: the first argument, NIMONY_DIR, or the one whose bin/ is in PATH.
#   ./build.sh [--profile] [folder of nimony] [output]
# --profile builds lengi twice. The first build counts which code runs while it checks a few test programs, and the C compiler
# uses the counts in the second one.
set -e
cd "$(dirname "$0")"
profile=
if [ "$1" = --profile ]; then profile=1; shift; fi
dir=${1:-$NIMONY_DIR}
if [ -z "$dir" ]; then
  exe=$(command -v nimony) || {
    echo "build.sh: nimony is not in PATH, name its checkout: ./build.sh /path/to/nimony" >&2; exit 1; }
  dir=$(dirname "$(dirname "$(readlink -f "$exe")")")
fi
[ -x "$dir/bin/nimony" ] && [ -d "$dir/src/lib" ] || {
  echo "build.sh: $dir is not a built checkout of Nimony, see Build in README.md" >&2; exit 1; }
dir=$(cd "$dir" && pwd)
out=${2:-bin/lengi}
commit() { [ -e "$1/.git" ] && git -C "$1" describe --always --dirty --exclude "*" 2>/dev/null || echo unknown; }
ln -sfn "$dir" compiler   # lengi uses the NIF reader of the compiler
mkdir -p bin
build() {   # build CACHE OUTPUT [OPTION]...
  cache=$1; to=$2; shift 2
  "$dir/bin/nimony" c -d:useMimalloc -d:release -d:lengiCommit="$(commit .)" -d:nimonyCommit="$(commit "$dir")" \
    --nimcache:"$cache" -o:"$to" "$@" src/lengi.nim
}
if [ -z "$profile" ]; then
  build nimcache/build "$out"
  echo "built $out"
  exit
fi

cache=nimcache/profile
rm -rf "$cache"   # counts of an older build do not fit
mkdir -p "$cache/counts"
if gcc --version 2>/dev/null | grep -q clang; then   # the compiler that Nimony calls, on macOS it is Clang
  count=-fprofile-instr-generate
  use="-fprofile-instr-use=$cache/counts/all.profdata"
  write=__llvm_profile_write_file
  merge=llvm-profdata
  if command -v xcrun >/dev/null; then merge="xcrun llvm-profdata"; fi
else
  count="-fprofile-generate -fprofile-update=single"   # the counts are written next to the object files
  use="-fprofile-use -fprofile-correction -Wno-missing-profile"
  write=__gcov_dump
  merge=
fi
# `quit` calls `_exit`, which leaves without writing the counts. This one writes them first.
cat >"$cache/ends.c" <<END
#include <stdlib.h>
int $write();
void _exit(int code) { $write(); _Exit(code); }
END
gcc -c -w -o "$cache/ends.o" "$cache/ends.c"
build "$cache" "$cache/lengi-counts" --passC:"$count" --passL:"$count $cache/ends.o"
for name in refs_and_trees hooks_rc hooks_effects variant_objects capacity threads_order threads_queue threads_pthread \
    memory_order c_strings c_files math_functions; do
  echo "counting: $name"
  LLVM_PROFILE_FILE="$PWD/$cache/counts/%p.profraw" "$cache/lengi-counts" --nimony:"$dir/bin/nimony" "tests/good/$name.nim" \
    >"$cache/out.txt" 2>&1 </dev/null || { cat "$cache/out.txt" >&2; echo "build.sh: $name failed" >&2; exit 1; }
done
if [ -n "$merge" ]; then
  $merge merge -o "$cache/counts/all.profdata" "$cache"/counts/*.profraw
elif [ -z "$(find "$cache/c" -name '*.gcda' | head -1)" ]; then
  echo "build.sh: the first build wrote no counts" >&2; exit 1
fi
build "$cache" "$out" --passC:"$use"
echo "built $out with a profile"
