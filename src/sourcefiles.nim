## The compiler parses a module again only if its file is newer than the parsed one. After `mv`, `cp -p` or the unpacking
## of an archive a file can have other content and an older time, and then the old program would be checked. So lengi
## keeps a hash of the content of every module of the program, and removes the parsed file of a module that has changed.

import std / [syncio, dirs, paths, files, strutils]
import cheaders

const Name = "/sources.txt"

proc hash(text: string): string =
  var h = 0xcbf29ce484222325'u64
  for c in items(text): h = (h xor uint64(ord(c))) * 0x100000001b3'u64
  result = $h

proc content(file: string): string =
  try: readFile(file) except: ""

proc forgetChanged*(cache: string) =
  ## Before the compiler runs.
  for line in splitLines(content(cache & Name)):
    let parts = line.split('\t')
    if parts.len == 3 and parts[0] != hash(content(parts[2])): discard tryRemoveFile(path(parts[1]))

proc noteSources*(cache: string) =
  ## After the compiler ran, also if it failed. A file that changed in the meantime is newer than the parsed one. A build
  ## file has `(do nifler (input "a.nim") (output "a.p.nif"))` for each module that is not from the library, each part
  ## on a line of its own.
  var text = ""
  try:
    for kind, file in walkDir(path(cache)):
      if not ($file).endsWith(".build.nif"): continue
      var source = ""
      var isParse = false
      for line in splitLines(content($file)):
        if line.contains("(do "): isParse = line.strip == "(do nifler"
        if not isParse: continue
        let names = quotedParts(line)
        if names.len == 0: continue
        if line.contains("(input "): source = names[0]
        elif line.contains("(output "): text.add hash(content(source)) & "\t" & names[0] & "\t" & source & "\n"
    writeFile cache & Name, text
  except: discard
