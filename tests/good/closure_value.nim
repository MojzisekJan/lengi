# lengi: --leaks
# The closure captures a copy of the field, not the object that holds the closure.
import std/syncio
type
  Button = ref object
    label: string
    onClick: nil proc () {.closure.}

proc makeButton(label: string): Button =
  let b = Button(label: label, onClick: nil)
  let text = b.label
  b.onClick = proc () {.closure.} =
    echo "clicked ", text
  result = b

proc main =
  let b = makeButton("ok")
  b.onClick()

main()
