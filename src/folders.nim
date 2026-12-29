## The C functions that list a folder: `opendir`, `readdir` and `closedir`, and `glob`, which finds files by a pattern.

import std / tables
import values, memory, code, cnames, transfer, externs

const
  DirSize = 136          ## of a `DIR`
  EntryPlace = 24        ## a part of it that lengi uses for the address of the last entry
  EntrySize = when defined(macosx): 1048 else: 280   ## of a `struct dirent`
  LengthPlace = 16       ## `d_reclen`, the size of the part that is in use
  # of a `glob_t`
  GlobSize = when defined(macosx): 88 else: 72
  FlagsPlace = 24
  ListPlace = when defined(macosx): 32 else: 8
  GlobAppend = when defined(macosx): 1'i32 else: 32'i32
  GlobOffsets = when defined(macosx): 2'i32 else: 8'i32
  GlobOwnCalls = when defined(macosx): 64'i32 else: 512'i32
  NoSpace = when defined(macosx): -1 else: 1

proc hostOpendir(path: pointer): unchecked pointer {.importc: "opendir", header: "<dirent.h>".}
proc hostReaddir(dir: pointer): unchecked pointer {.importc: "readdir", header: "<dirent.h>".}
proc hostClosedir(dir: pointer): int32 {.importc: "closedir", header: "<dirent.h>".}

proc hostGlob(pattern: pointer; flags: int32; onError: nil pointer; found: pointer): int32 {.importc: "glob", header: "<glob.h>".}
proc hostGlobfree(found: pointer) {.importc: "globfree", header: "<glob.h>".}
proc hostStrlen(s: pointer): int {.importc: "strlen", header: "<string.h>".}

proc openFolder(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  var path: Buffer = @[]
  result = fetchCString(m, toPointer(a[0]), path)
  if result.failed: return
  let dir = hostOpendir(data(path))
  if dir == nil: return
  result = blockFor(m, h, DirSize, true, dest)
  if result.failed or dest.bits == 0'u64: discard hostClosedir(dir)
  else: h.files[int32(dest.prov)] = Handle(kind: OpenFolder, at: dir)

proc freeEntry(m: Machine; h: Host; dir: Pointer): Failure =
  var entry = number(0)
  result = loadScalar(m.mem, dir + EntryPlace, 8, 8, entry)
  if not result.failed and entry.bits != 0'u64: result = heapFree(m, toPointer(entry), h.site)

proc nextEntry(m: Machine; h: Host; dir: Pointer; hostDir: pointer; dest: var Scalar): Failure =
  ## The next call may overwrite the entry, so the old one is freed and its use is an error.
  let entry = hostReaddir(hostDir)
  result = ok()
  if entry == nil: return
  result = freeEntry(m, h, dir)
  if not result.failed: result = heapAlloc(m, EntrySize, false, h.site, dest)
  if not result.failed and dest.bits == 0'u64:      # in the compiled program the entry needs no block
    result = failure(Unsupported, "readdir while the heap has no room")
  if not result.failed: result = storeScalar(m.mem, dir + EntryPlace, 8, 8, dest)
  if result.failed: return
  let bytes = cast[ptr UncheckedArray[uint8]](entry)
  let size = min(int(bytes[LengthPlace]) or (int(bytes[LengthPlace + 1]) shl 8), EntrySize)
  var s = buffer(size)
  for i in 0 ..< size: s[i] = bytes[i]
  result = put(m, toPointer(dest), s, size)

proc copyPaths(m: Machine; h: var Host; found: Buffer; dest: Pointer; isFull: var bool): Failure =
  ## Each path and the list of them are heap blocks of the program, `globfree` frees them.
  let fields = cast[ptr UncheckedArray[uint64]](addr found[0])
  let paths = cast[ptr UncheckedArray[pointer]](fields[ListPlace div 8])
  let count = int(fields[0])
  result = put(m, dest, found, FlagsPlace + 4)
  if result.failed: return
  var list = number(0)
  if fields[ListPlace div 8] != 0'u64:
    result = blockFor(m, h, 8 * (count + 1), true, list)
    if not result.failed and list.bits == 0'u64: isFull = true
    for i in 0 ..< count:
      if result.failed: return
      if isFull: break
      let size = hostStrlen(paths[i]) + 1
      let bytes = cast[ptr UncheckedArray[uint8]](paths[i])
      var text = buffer(size)
      for k in 0 ..< size: text[k] = bytes[k]
      var path = number(0)
      result = blockFor(m, h, size, false, path)
      if not result.failed and path.bits == 0'u64:
        isFull = true
        break
      if not result.failed: result = put(m, toPointer(path), text, size)
      if not result.failed: result = storeScalar(m.mem, toPointer(list) + 8 * i, 8, 8, path)
  if not result.failed: result = storeScalar(m.mem, dest + ListPlace, 8, 8, list)
  touch m, dest + ListPlace, 8, true

proc findPaths(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  let flags = int32Of(a[1])
  if (flags and (GlobAppend or GlobOffsets or GlobOwnCalls)) != 0'i32:
    return failure(Unsupported, "glob with the flags " & $flags)
  if a[2].bits != 0'u64: return failure(Unsupported, "glob with a function for errors")
  var pattern: Buffer = @[]
  result = fetchCString(m, toPointer(a[0]), pattern)
  if result.failed: return
  var found = buffer(GlobSize)
  dest = number(int(hostGlob(data(pattern), flags, nil, data(found))))
  keepErrno m, h
  var isFull = false
  result = copyPaths(m, h, found, toPointer(a[3]), isFull)
  if isFull: dest = number(NoSpace)
  hostGlobfree data(found)

proc forgetPaths(m: Machine; h: Host; found: Pointer): Failure =
  var count = number(0)
  var list = number(0)
  result = loadScalar(m.mem, found, 8, 8, count)
  if not result.failed: result = loadScalar(m.mem, found + ListPlace, 8, 8, list)
  if result.failed: return
  if not count.init or not list.init:
    return failure(UninitUse, "globfree reads a glob_t without a value", found.prov)
  if list.bits == 0'u64: return
  for i in 0 ..< int(count.bits):
    var path = number(0)
    result = loadScalar(m.mem, toPointer(list) + 8 * i, 8, 8, path)
    if not result.failed and path.bits != 0'u64: result = heapFree(m, toPointer(path), h.site)
    if result.failed: return
  result = heapFree(m, toPointer(list), h.site)
  if not result.failed: result = storeScalar(m.mem, found, 8, 8, number(0))
  if not result.failed: result = storeScalar(m.mem, found + ListPlace, 8, 8, number(0))
  touch m, found, GlobSize, true

proc folderCall*(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  if f == FnOpendir:
    result = openFolder(m, h, a, dest)
    keepErrno m, h
    return
  if f == FnGlob: return findPaths(m, h, a, dest)
  if f == FnGlobfree: return forgetPaths(m, h, toPointer(a[0]))
  let p = settled(m.mem, toPointer(a[0]))
  var dir: nil pointer = nil
  result = openHandle(m, h, f, p, DirSize, OpenFolder, dir)
  if result.failed or dir == nil: return
  if f == FnReaddir:
    result = nextEntry(m, h, p, dir, dest)
    keepErrno m, h
    return
  dest = number(int(hostClosedir(dir)))
  keepErrno m, h
  h.files.del int32(p.prov)
  result = freeEntry(m, h, p)
  if not result.failed: result = heapFree(m, p, h.site)
