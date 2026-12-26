# expect: leak 10
# onOpen does not use `form`, but it shares its variables with the closure that does.
import std/syncio
type
  Form = ref object
    title: string
    onOpen: nil proc () {.closure.}

proc makeForm(title: string): Form =
  var opened = 0
  let form = Form(title: title, onOpen: nil)
  form.onOpen = proc () {.closure.} =
    inc opened
  let show = proc () {.closure.} =
    echo form.title, " opened ", opened
  form.onOpen()
  show()
  result = form

proc main =
  let f = makeForm("settings")
  echo f.title

main()
