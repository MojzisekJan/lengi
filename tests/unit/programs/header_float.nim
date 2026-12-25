## A constant with a type that cannot be read from a header.
import std/syncio

{.feature: "assumeSync".}

var Scale {.importc: "SCALE", header: "second.h".}: float
echo Scale
