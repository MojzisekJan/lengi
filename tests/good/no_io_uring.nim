import std / [syncio, ioring]

{.feature: "assumeSync".}

proc hello() {.passive.} = echo "from a passive proc"

hello()
echo "done"
