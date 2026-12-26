# expect: leak 10
# The closure is made by another closure, and its variables refer to those of makeButton.
import std/syncio
type
  Button = ref object
    label: string
    onClick: nil proc () {.closure.}

proc makeButton(label: string): Button =
  let b = Button(label: label, onClick: nil)
  let install = proc () {.closure.} =
    var clicks = 0
    b.onClick = proc () {.closure.} =
      inc clicks
      echo "clicked ", b.label, " ", clicks
  install()
  result = b

proc main =
  let b = makeButton("ok")
  b.onClick()

main()
