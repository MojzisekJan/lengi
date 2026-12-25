## The C functions that list a folder: `opendir`, `readdir` and `closedir`.

import std / tables
import values, memory, code, cnames, transfer, externs

const
  DirSize = 136          ## of a `DIR`
  EntryPlace = 24        ## a part of it that lengi uses for the address of the last entry
  EntrySize = when defined(macosx): 1048 else: 280   ## of a `struct dirent`
  LengthPlace = 16       ## `d_reclen`, the size of the part that is in use

proc hostOpendir(path: pointer): unchecked pointer {.importc: "opendir", header: "<dirent.h>".}
proc hostReaddir(dir: pointer): unchecked pointer {.importc: "readdir", header: "<dirent.h>".}
proc hostClosedir(dir: pointer): int32 {.importc: "closedir", header: "<dirent.h>".}

proc openFolder(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  var path: Buffer = @[]
  result = fetchCString(m, toPointer(a[0]), path)
  if result.failed: return
  let dir = hostOpendir(data(path))
  if dir == nil: return
  result = heapAlloc(m, DirSize, true, h.site, dest)
  h.files[int32(dest.prov)] = dir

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
  if not result.failed: result = storeScalar(m.mem, dir + EntryPlace, 8, 8, dest)
  if result.failed: return
  let bytes = cast[ptr UncheckedArray[uint8]](entry)
  let size = min(int(bytes[LengthPlace]) or (int(bytes[LengthPlace + 1]) shl 8), EntrySize)
  var s = buffer(size)
  for i in 0 ..< size: s[i] = bytes[i]
  result = put(m, toPointer(dest), s, size)

proc folderCall*(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  if f == FnOpendir:
    result = openFolder(m, h, a, dest)
    keepErrno m, h
    return
  let p = settled(m.mem, toPointer(a[0]))
  var dir: nil pointer = nil
  result = openHandle(m, h, f, p, DirSize, "DIR", dir)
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
