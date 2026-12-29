## A program whose `main` is in a C file. It gets a folder like one that the compiler of Nimony makes, but with a build file
## only: it names the C files and the options for the C compiler, and `cfiles.nim` reads it.
##
## The compiler of Nim 2 makes C files with the lines of the Nim files, so its programs are run in the same way.

import std / [strutils, syncio, os, paths, files, dirs]
import values, cheaders, cachefiles, cfiles, modules

type
  CFile* = object
    path*: string
    options*: seq[string]

const NimMark = "(nim "

proc escaped(s: string): string =
  ## As a NIF string.
  const Digits = "0123456789ABCDEF"
  result = "\""
  for c in items(s):
    if c in {'a'..'z', 'A'..'Z', '0'..'9', '/', '.', '_', '-', '=', '+', ',', ' '}: result.add c
    else: result.add "\\" & Digits[ord(c) shr 4] & Digits[ord(c) and 15]
  result.add "\""

proc writeProgram*(folder, name, compiler: string; sources: seq[CFile]; library = ""): string =
  ## Makes `folder/c/name`. `library` is the folder with the library of Nim. Returns "" or the error message.
  var text = "(.nif27)\n(stmts\n " & ProgramMark & "\n (cmd :cc "
  for part in compiler.splitWhitespace(): text.add escaped(part) & " "
  text.add "\"-c\"(args)(input))\n"
  if library.len > 0: text.add " " & NimMark & escaped(library) & ")\n"
  for source in sources:
    text.add " (do cc (input " & escaped(source.path) & ")\n  (args"
    for option in source.options: text.add " " & escaped(option)
    text.add "))\n"
  text.add ")\n"
  let dir = folder & "/c/" & name
  try: createDir path(dir)
  except: discard
  result = if replaceFile(dir & ".final.build.nif", text): "" else: "cannot write to the folder " & folder

proc isCProgram*(dir: string): bool = buildFile(dir).contains(ProgramMark)

proc loadCProgram*(p: Program; dir: string): string =
  ## Returns "" or the error message.
  let build = buildFile(dir)
  let at = build.find(NimMark)
  if at >= 0:
    p.hasNim = true
    let folders = quotedParts(build.substr(at, build.find(')', at)))
    if folders.len == 0: return "the build file of " & dir & " does not name the library of Nim"
    nimFolder = folders[0]
  loadCFiles p, dir
  result = ""
  if p.cProblems.len > 0: return p.cProblems[0]
  let s = findExportedProc(p, "main")
  if s == NoSymId: result = "no function main in the C files"
  else: setMain p, s

proc stringAt(text: string; i: var int): string =
  ## The JSON string that begins at `i`, which goes behind it. The names of files have no other escapes.
  result = ""
  inc i
  while i < text.len and text[i] != '"':
    if text[i] == '\\' and i + 1 < text.len: inc i
    result.add text[i]
    inc i
  inc i

proc shellWords(command: string): seq[string] =
  ## Without the quotes.
  result = @[]
  var word = ""
  var quote = ' '
  var isWord = false
  for c in items(command):
    if quote != ' ':
      if c == quote: quote = ' '
      else: word.add c
    elif c == '\'' or c == '"':
      quote = c
      isWord = true
    elif c in {' ', '\n', '\t'}:
      if isWord: result.add word
      word = ""
      isWord = false
    else:
      word.add c
      isWord = true
  if isWord: result.add word

proc nimSources*(description: string): seq[CFile] =
  ## The C files in the text of the `.json` file that `nim c --compileOnly` writes: a list with pairs of a file and the command
  ## that compiles it.
  result = @[]
  var i = description.find("\"compile\"")
  if i < 0: return
  i = description.find('[', i) + 1
  while i < description.len and description[i] != ']':
    if description[i] == '[':
      var parts: seq[string] = @[]
      while i < description.len and description[i] != ']':
        if description[i] == '"': parts.add stringAt(description, i)
        else: inc i
      if parts.len == 2:
        var file = CFile(path: parts[0], options: @[])
        let words = shellWords(parts[1])
        var k = 1
        while k < words.len:
          if words[k] == "-o": inc k
          elif words[k] != "-c" and words[k] != parts[0]: file.options.add words[k]
          inc k
        result.add file
    inc i

proc libraryOf*(sources: seq[CFile]): string =
  ## The folder of the library of Nim, with a slash at the end, or "".
  for source in sources:
    for option in source.options:
      if option.startsWith("-I") and fileExists(path(option.substr(2) & "/nimbase.h")): return option.substr(2) & "/"
  result = ""
