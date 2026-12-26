# lengi: --leaks
# The cycle of object and closure is broken before the object is released.
import std/syncio
type
  Button = ref object
    label: string
    onClick: nil proc () {.closure.}

proc makeButton(label: string): Button =
  let b = Button(label: label, onClick: nil)
  b.onClick = proc () {.closure.} =
    echo "clicked ", b.label
  result = b

proc main =
  let b = makeButton("ok")
  b.onClick()
  b.onClick = nil

main()
