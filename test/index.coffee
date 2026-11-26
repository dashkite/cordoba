import { test, success } from "@dashkite/amen"
import print from "@dashkite/amen-console"
import flowTests from "./flow"
import routerTests from "./router"

do ->

  print await test "Dashkite Cordoba", [
    do flowTests
    do routerTests
  ]

  process.exit if success then 0 else 1
