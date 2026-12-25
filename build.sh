#!/bin/sh
# Builds bin/lengi. Needs a built checkout of Nimony: the first argument, NIMONY_DIR, or the one whose bin/ is in PATH.
#   ./build.sh [folder of nimony] [output]
set -e
cd "$(dirname "$0")"
dir=${1:-$NIMONY_DIR}
if [ -z "$dir" ]; then
  exe=$(command -v nimony) || {
    echo "build.sh: nimony is not in PATH, name its checkout: ./build.sh /path/to/nimony" >&2; exit 1; }
  dir=$(dirname "$(dirname "$(readlink -f "$exe")")")
fi
[ -x "$dir/bin/nimony" ] && [ -d "$dir/src/lib" ] || {
  echo "build.sh: $dir is not a built checkout of Nimony, see Build in README.md" >&2; exit 1; }
dir=$(cd "$dir" && pwd)
commit() { [ -e "$1/.git" ] && git -C "$1" describe --always --dirty --exclude "*" 2>/dev/null || echo unknown; }
ln -sfn "$dir" compiler   # lengi uses the NIF reader of the compiler
mkdir -p bin
"$dir/bin/nimony" c -d:useMimalloc -d:release -d:lengiCommit="$(commit .)" -d:nimonyCommit="$(commit "$dir")" \
  --nimcache:nimcache/build -o:"${2:-bin/lengi}" src/lengi.nim
echo "built ${2:-bin/lengi}"
