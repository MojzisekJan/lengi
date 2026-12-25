# expect: leak 12
# router -> route -> closure -> router
import std/syncio
type
  Handler = proc (n: int): int {.closure.}
  Route = ref object
    handler: Handler
  Router = ref object
    routes: seq[Route]
    calls: int
proc work() =
  let router = Router(routes: @[], calls: 0)
  let route = Route(handler: proc (n: int): int {.closure.} =
    inc router.calls
    result = n + router.calls)
  router.routes.add route
  echo route.handler(1)
work()
