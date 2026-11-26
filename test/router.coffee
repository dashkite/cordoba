import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import Registry from "@dashkite/registry"
import Router from "@dashkite/cordoba"
import {
  centralParkFlows
  createRouteTable
  createNavigation
  waitMicrotasks
} from "./helpers"

export default ->
  registryTestDone = undefined
  registryTestReady = new Promise ( resolve ) ->
    registryTestDone = resolve

  test "Router.run compatibility & flow integration", [

    test "preserves Registry application + presence Topic + hooks", ->
      events = []
      navigation = createNavigation "/posts"
      router = createRouteTable ( context ) ->
        events.push
          stage: "apply"
          name: context.data.name
          connected: context.connected
          connecting: context.connecting
        context

      Registry.set "application", router

      before = ( source ) ->
        for await context from source
          events.push
            stage: "before"
            name: context.data.name
            connected: context.connected
            connecting: context.connecting
          yield context
        return

      after = ( source ) ->
        for await context from source
          events.push
            stage: "after"
            name: context.data.name
            connecting: context.connecting
          yield context
        return

      handle = await Router.run
        before: before
        after: after
        navigation: navigation
        initialTarget: "/posts"

      try
        presence = await Registry.get "presence"
        assert.equal handle.presence, presence

        assert.deepEqual events, [
          {
            stage: "before"
            name: "posts view"
            connected: false
            connecting: false
          }
          {
            stage: "apply"
            name: "posts view"
            connected: false
            connecting: false
          }
          { stage: "after", name: "posts view", connecting: false }
        ]

        await handle.navigate { name: "connect" }
        await handle.navigate { name: "post view", bindings: { post: "p9" }}
        assert.equal events[ 6 ].stage, "before"
        assert.equal events[ 6 ].connecting, true

        presence.publish { name: "connect" }
        await waitMicrotasks()
        await handle.navigate { name: "post edit", bindings: { post: "p9" }}
        assert.equal events[ 9 ].connected, true
        assert.equal events[ 9 ].connecting, false

        presence.publish { name: "disconnect" }
        await waitMicrotasks()
        await handle.navigate { name: "posts view" }
        assert.equal events[ 12 ].connected, false
      finally
        do handle.dispose
        do registryTestDone

    test "supports explicit flows and router without Registry", ->
      await registryTestReady
      navigation = createNavigation "/posts"
      navigateTypes = []
      navigation.addEventListener "navigate", ( event ) ->
        navigateTypes.push event.navigationType

      router = createRouteTable()
      handle = await Router.run
        flows: centralParkFlows
        router: router
        navigation: navigation
        initialTarget: { name: "post edit", bindings: { post: "p5" }}

      try
        assert.equal handle.flow.current.name, "post edit"
        await handle.emit { scope: "remove", name: "success" }
        assert.equal handle.flow.current.name, "posts view"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts"
        assert.equal navigateTypes[ navigateTypes.length - 1 ], "replace"
      finally
        do handle.dispose

    test "rejects invalid application argument", ->
      badRun = -> Router.run "invalid"
      await assert.rejects badRun, "cordoba: application must be an object"

  ]
