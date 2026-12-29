## Runs itself once more as another process.
import std / [syncio, os, cmdline]
{.feature: "externalProofs".}

proc below(x: int): int {.ensures: result < 3.} = x

echo below(paramCount())
if paramCount() == 0: echo execShellCmd(quoteShell(paramStr(0)) & " child")
