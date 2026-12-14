import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { Flow } from "@dashkite/cordoba"
import {
  centralParkFlows
  createRouteTable
  createNavigation
  waitMicrotasks
} from "./helpers"

runTransitionTests = ->
  test "resolveTransition & resolveBindings", [

    test "prefers scoped event on active route over unqualified event", ->
      onEditRemove = Flow.resolveTransition centralParkFlows, "post edit",
        scope: "remove"
        name: "success"
      assert.equal onEditRemove.target, "posts view"
      assert.equal onEditRemove.replace, true

      onEditSave = Flow.resolveTransition centralParkFlows, "post edit",
        name: "success"
      assert.equal onEditSave.target, "post view"

      onCommentAdd = Flow.resolveTransition centralParkFlows, "post view",
        scope: "comment-add"
        name: "success"
      assert.equal onCommentAdd.target, "post view"
      assert.equal onCommentAdd.replace, true

    test "falls back from scoped event to unqualified route event", ->
      transition = Flow.resolveTransition centralParkFlows, "post add",
        scope: "save"
        name: "success"
      assert.equal transition.target, "post view"
      assert.equal transition.bindings.post, "$result.address"

    test "falls back to $global scoped then unqualified transitions", ->
      flows =
        $global:
          "auth.failure":
            target: "connect"
            replace: true
          failure:
            target: "posts view"
        "post view": {}

      scopedGlobal = Flow.resolveTransition flows, "post view",
        scope: "auth"
        name: "failure"
      assert.equal scopedGlobal.target, "connect"
      assert.equal scopedGlobal.replace, true

      plainGlobal = Flow.resolveTransition flows, "post view",
        scope: "other"
        name: "failure"
      assert.equal plainGlobal.target, "posts view"

      missing = Flow.resolveTransition flows, "post view",
        name: "onboard"
      assert.equal missing, undefined

    test "rejects dotted or invalid event.name in resolveTransition", ->
      badScoped = ->
        Flow.resolveTransition centralParkFlows, "post view",
          name: "remove.success"
      assert.throws badScoped,
        "cordoba: event.name must not contain '.' (use { scope, name } instead)"

      badIdentifier = ->
        Flow.resolveTransition centralParkFlows, "post view",
          name: "123-invalid"
      assert.throws badIdentifier,
        "cordoba: event.name must be a valid identifier without '.'"

    test "validates Reactive selector patterns via Flow.isValidSelector", ->
      validPatterns = [
        "success"
        "bad-request"
        "unprocessable-entity"
        "remove.success"
        "response.bad-gateway"
        "*.conflict"
        "response.*"
        "*"
        "!cancel"
        "!auth.failure"
        "!*"
        "bad-request, conflict, unprocessable-entity"
        "response.conflict, *.bad-gateway"
        "conflict[operation]"
        "conflict[!operation]"
        "conflict[operation='add']"
        "conflict[operation=\"add\"]"
        "value[url='https://dashkite.com?a=1&b=2']"
        "value[tags='a,b|c[0]']"
        "*[operation='add']"
      ]
      for pattern in validPatterns
        assert.equal ( Flow.isValidSelector pattern ), true

      invalidPatterns = [
        undefined
        null
        42
        {}
        []
        ""
        "   "
        "success\nfailure"
        ",success"
        "success,"
        "success, , failure"
        ","
        "success & failure"
        "success | failure"
        "bad-request, conflict | not-found"
        "conflict[operation"
        "conflict]"
        "conflict[[operation]]"
        "conflict[operation='add]"
        "conflict[]"
        "conflict[operation=add]"
        "conflict[a='1'][b='2']"
        "123bad"
        "a.b.c"
        "*.*"
        "success failure"
        "$global"
        "[operation]"
        "!"
      ]
      for pattern in invalidPatterns
        assert.equal ( Flow.isValidSelector pattern ), false
      return

    test "matches comma-separated and property selectors by specificity", ->
      flows =
        "post edit":
          "!cancel":
            target: "not-cancel"
          "*":
            target: "wildcard"
          "*[operation='edit']":
            target: "wildcard-prop"
          "bad-request, conflict, unprocessable-entity":
            target: "validation-error"
          "conflict[operation='edit']":
            target: "conflict-edit"
          "response.*":
            target: "response-any"
          "response.*[operation='edit']":
            target: "response-any-edit"
          "response.conflict":
            target: "response-conflict"
          "response.conflict[operation='edit']":
            target: "response-conflict-edit"

      pick = ( event ) ->
        ( Flow.resolveTransition flows, "post edit", event )?.target

      assert.equal ( pick { name: "not-found" }), "not-cancel"
      assert.equal ( pick { name: "cancel" }), "wildcard"
      assert.equal ( pick { name: "not-found", operation: "edit" }),
        "wildcard-prop"
      assert.equal ( pick { scope: "model", name: "unprocessable-entity" }),
        "validation-error"
      assert.equal ( pick { scope: "model", name: "conflict" }),
        "validation-error"
      assert.equal (
        pick { scope: "model", name: "conflict", operation: "edit" }
      ), "conflict-edit"
      assert.equal ( pick { scope: "response", name: "bad-gateway" }),
        "response-any"
      assert.equal (
        pick { scope: "response", name: "bad-gateway", operation: "edit" }
      ), "response-any-edit"
      assert.equal ( pick { scope: "response", name: "conflict" }),
        "response-conflict"
      assert.equal (
        pick { scope: "response", name: "conflict", operation: "edit" }
      ), "response-conflict-edit"

      tieFlows =
        "post add":
          "bad-request, conflict":
            target: "first"
          "conflict, unprocessable-entity":
            target: "second"
      tied = Flow.resolveTransition tieFlows, "post add",
        scope: "response"
        name: "conflict"
      assert.equal tied.target, "first"

    test "resolves event.origin route precedence and skips stale origin", ->
      flows =
        $global:
          "bad-gateway":
            target: "connect"
          conflict:
            target: "posts view"
        "post add":
          "bad-request, conflict, unprocessable-entity":
            target: "post add"
            replace: true
        "post view":
          "not-found":
            target: "posts view"
            replace: true

      rollback = Flow.resolveTransition flows, "post view",
        scope: "response"
        name: "conflict"
        origin:
          route: "post add"
          target: "post view"
      assert.equal rollback.target, "post add"
      assert.equal rollback.replace, true

      currentFallback = Flow.resolveTransition flows, "post view",
        scope: "response"
        name: "not-found"
        origin:
          route: "post add"
          target: "post view"
      assert.equal currentFallback.target, "posts view"

      globalFallback = Flow.resolveTransition flows, "post view",
        scope: "response"
        name: "bad-gateway"
        origin:
          route: "post add"
          target: "post view"
      assert.equal globalFallback.target, "connect"

      stale = Flow.resolveTransition flows, "author view",
        scope: "response"
        name: "conflict"
        origin:
          route: "post add"
          target: "post view"
      assert.equal stale, undefined

    test "resolves $bindings, $result, $actor, $data, $identity, literals", ->
      template =
        post: "$result.address"
        slug: "$result.meta.slug"
        existing: "$bindings.post"
        author: "$actor.address"
        title: "$data.title"
        user: "$identity"
        mode: "preview"
      context =
        result: { address: "p42", meta: { slug: "hello-world" }}
        bindings: { post: "p1" }
        actor: { address: "a7" }
        data: { title: "Central Park" }
        identity: "ada@dashkite.io"

      resolved = Flow.resolveBindings template, context
      assert.deepEqual resolved,
        post: "p42"
        slug: "hello-world"
        existing: "p1"
        author: "a7"
        title: "Central Park"
        user: "ada@dashkite.io"
        mode: "preview"

      assert.deepEqual ( Flow.resolveBindings undefined, {}), {}

    test "rejects unknown $ binding expression roots", ->
      bad = -> Flow.resolveBindings { post: "$unknown.address" }, {}
      assert.throws bad, "cordoba: unknown binding expression $unknown.address"

  ]

runLifecycleNavigationTests = ->
  test "Flow Navigator lifecycle over @virtualstate/navigation", [

    test "preserves $return across guarded route -> connect -> success", ->
      visited = []
      authenticated = false
      navigation = createNavigation "/posts"
      onApply = ( context ) ->
        visited.push
          name: context.data.name
          bindings: context.bindings
          url: context.url.pathname
        context
      router = createRouteTable onApply, protectedRoutes: [ "post add" ]

      flow = undefined
      before = ( source ) ->
        for await context from source
          if ( !context.data.public ) && ( !authenticated )
            flow.emit
              name: "authenticate"
              destination:
                name: context.data.name
                bindings: context.bindings
          else
            yield context
        return

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation
        before: before

      navigateTypes = []
      navigation.addEventListener "navigate", ( event ) ->
        navigateTypes.push event.navigationType

      try
        await flow.start "/posts"
        assert.equal flow.current.name, "posts view"

        await flow.navigate { name: "post add" }
        await waitMicrotasks()
        assert.equal flow.current.name, "connect"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/connect"
        assert.equal ( visited.some ( v ) -> v.name == "post add" ), false

        authenticated = true
        await flow.emit { name: "success" }
        assert.equal flow.current.name, "post add"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts/add"
        assert.equal navigateTypes[ navigateTypes.length - 1 ], "replace"
      finally
        do flow.dispose

    test "preserves $return across connect -> onboard -> author add", ->
      visited = []
      authenticated = false
      navigation = createNavigation "/posts"
      onApply = ( context ) ->
        visited.push
          name: context.data.name
          bindings: context.bindings
        context
      router = createRouteTable onApply, protectedRoutes: [ "post edit" ]

      flow = undefined
      before = ( source ) ->
        for await context from source
          if ( !context.data.public ) && ( !authenticated )
            flow.emit
              name: "authenticate"
              destination:
                name: context.data.name
                bindings: context.bindings
          else
            yield context
        return

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation
        before: before

      navigateTypes = []
      navigation.addEventListener "navigate", ( event ) ->
        navigateTypes.push event.navigationType

      try
        await flow.start "/posts"
        await flow.navigate { name: "post edit", bindings: { post: "p1" }}
        await waitMicrotasks()
        assert.equal flow.current.name, "connect"

        authenticated = true
        await flow.emit { name: "onboard" }
        assert.equal flow.current.name, "author add"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/authors/add"
        assert.equal navigateTypes[ navigateTypes.length - 1 ], "replace"

        await flow.emit { name: "success" }
        assert.equal flow.current.name, "post edit"
        assert.equal flow.current.bindings.post, "p1"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts/p1/edit"
        assert.equal navigateTypes[ navigateTypes.length - 1 ], "replace"
      finally
        do flow.dispose

    test "preserves $return via event.preserveDestination", ->
      authenticated = false
      navigation = createNavigation "/posts"
      router = createRouteTable undefined, protectedRoutes: [ "post edit" ]
      flows =
        $global:
          authenticate:
            target: "connect"
        connect:
          success:
            target: "$return"
            fallback: "posts view"
            replace: true
          onboard:
            target: "author add"
            replace: true
        "author add":
          success:
            target: "$return"
            fallback: "posts view"
            replace: true

      flow = undefined
      before = ( source ) ->
        for await context from source
          if ( !context.data.public ) && ( !authenticated )
            flow.emit
              name: "authenticate"
              preserveDestination: true
              destination:
                name: context.data.name
                bindings: context.bindings
          else
            yield context
        return

      flow = Flow.make
        flows: flows
        router: router
        navigation: navigation
        before: before

      navigateTypes = []
      navigation.addEventListener "navigate", ( event ) ->
        navigateTypes.push event.navigationType

      try
        await flow.start "/posts"
        await flow.navigate { name: "post edit", bindings: { post: "p1" }}
        await waitMicrotasks()
        assert.equal flow.current.name, "connect"

        authenticated = true
        await flow.emit { name: "onboard" }
        assert.equal flow.current.name, "author add"

        await flow.emit { name: "success" }
        assert.equal flow.current.name, "post edit"
        assert.equal flow.current.bindings.post, "p1"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts/p1/edit"
        assert.equal navigateTypes[ navigateTypes.length - 1 ], "replace"

        await flow.emit
          name: "authenticate"
          preserveDestination: true
          route: "post edit"
          bindings: { post: "p2" }
        assert.equal flow.current.name, "connect"

        await flow.emit { name: "success" }
        assert.equal flow.current.name, "post edit"
        assert.equal flow.current.bindings.post, "p2"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts/p2/edit"

        await flow.emit
          name: "authenticate"
          destination: { name: "post add", bindings: {}}
        assert.equal flow.current.name, "connect"

        await flow.emit { name: "success" }
        assert.equal flow.current.name, "posts view"
      finally
        do flow.dispose

    test "uses fallback when $return has no saved destination", ->
      navigation = createNavigation "/connect"
      router = createRouteTable()
      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation

      navigateTypes = []
      navigation.addEventListener "navigate", ( event ) ->
        navigateTypes.push event.navigationType

      try
        await flow.start "/connect"
        assert.equal flow.current.name, "connect"

        await flow.emit { name: "success" }
        assert.equal flow.current.name, "posts view"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts"
        assert.equal navigateTypes[ navigateTypes.length - 1 ], "replace"
      finally
        do flow.dispose

    test "executes same-URL refresh on comment-add.success with replace", ->
      applies = []
      navigation = createNavigation "/posts/p1"
      router = createRouteTable ( context ) ->
        applies.push context.url.pathname
        context

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation

      navigateTypes = []
      navigation.addEventListener "navigate", ( event ) ->
        navigateTypes.push event.navigationType

      try
        await flow.start "/posts/p1"
        initialCount = navigation.entries().length
        assert.equal applies.length, 1

        await flow.emit
          scope: "comment-add"
          name: "success"
        assert.equal applies.length, 2
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts/p1"
        assert.equal navigateTypes[ navigateTypes.length - 1 ], "replace"
        assert.equal navigation.entries().length, initialCount

        await flow.emit
          scope: "comment-remove"
          name: "success"
        assert.equal applies.length, 3
        assert.equal navigation.entries().length, initialCount

        await flow.emit
          scope: "remove"
          name: "success"
        assert.equal flow.current.name, "posts view"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts"
        assert.equal navigateTypes[ navigateTypes.length - 1 ], "replace"
      finally
        do flow.dispose

    test "resolves $result.address on post add success", ->
      navigation = createNavigation "/posts/add"
      router = createRouteTable()
      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation

      try
        await flow.start "/posts/add"
        assert.equal flow.current.name, "post add"

        await flow.emit
          name: "success"
          result: { address: "post-99" }
        assert.equal flow.current.name, "post view"
        assert.equal flow.current.bindings.post, "post-99"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts/post-99"
      finally
        do flow.dispose

    test "clears $return on cancel and disconnect and invokes onDisconnect", ->
      disconnected = []
      navigation = createNavigation "/posts"
      router = createRouteTable()
      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation
        onDisconnect: ( event ) ->
          disconnected.push event.name

      try
        await flow.start "/posts"
        await flow.emit
          name: "authenticate"
          destination: { name: "post add", bindings: {}}
        assert.equal flow.current.name, "connect"

        await flow.emit { name: "cancel" }
        assert.equal flow.current.name, "posts view"

        await flow.navigate { name: "connect" }
        await flow.emit { name: "success" }
        assert.equal flow.current.name, "posts view"

        await flow.emit
          name: "authenticate"
          destination: { name: "post add", bindings: {}}
        await flow.emit { name: "disconnect" }
        assert.equal disconnected.length, 1
        assert.equal flow.current.name, "posts view"

        await flow.navigate { name: "connect" }
        await flow.emit { name: "success" }
        assert.equal flow.current.name, "posts view"
      finally
        do flow.dispose

    test "dispose stops bridge listener and rejects post-dispose actions", ->
      applies = []
      navigation = createNavigation "/posts"
      router = createRouteTable ( context ) ->
        applies.push context.data.name
        context

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation

      await flow.start "/posts"
      assert.equal applies.length, 1

      do flow.dispose
      do flow.dispose

      nextUrl = "https://central-park.test/posts/p2"
      await ( navigation.navigate nextUrl ).finished
      await waitMicrotasks()
      assert.equal applies.length, 1

      emitAfterDispose = -> flow.emit { name: "success" }
      await assert.rejects emitAfterDispose,
        "cordoba: flow navigator has been disposed"

      navigateAfterDispose = -> flow.navigate { name: "posts view" }
      await assert.rejects navigateAfterDispose,
        "cordoba: flow navigator has been disposed"

  ]

runBoundaryTests = ->
  test "Flow boundary validations", [

    test "Flow.make validates flows and router preconditions", ->
      assert.throws ( -> Flow.make null ), "cordoba: options must be an object"

      badFlows = -> Flow.make { flows: "invalid", router: createRouteTable() }
      assert.throws badFlows, "cordoba: flows must be an object"

      badRouter = -> Flow.make { flows: {}, router: {}}
      assert.throws badRouter, "cordoba: router must provide query and link"

      badSelector = ->
        Flow.make
          flows:
            "post add":
              "conflict & bad-request":
                target: "posts view"
          router: createRouteTable()
      assert.throws badSelector,
        "cordoba: invalid event selector conflict & bad-request"

    test "rejects $return without saved destination or fallback", ->
      navigation = createNavigation "/connect"
      router = createRouteTable()
      flows =
        connect:
          success:
            target: "$return"
      flow = Flow.make
        flows: flows
        router: router
        navigation: navigation

      try
        await flow.start "/connect"
        emitMissingReturn = -> flow.emit { name: "success" }
        await assert.rejects emitMissingReturn,
          "cordoba: $return has no saved destination and no fallback"
      finally
        do flow.dispose

    test "emit validates event identifiers and accepts Chicago events", ->
      navigation = createNavigation "/posts"
      flow = Flow.make
        flows: centralParkFlows
        router: createRouteTable()
        navigation: navigation

      try
        await flow.start "/posts"
        emitBlank = -> flow.emit { name: "   " }
        await assert.rejects emitBlank,
          "cordoba: event.name must be a non-empty string"

        emitDotted = -> flow.emit { name: "comment-add.success" }
        expectedDotted = "cordoba: event.name must not contain '.' " +
          "(use { scope, name } instead)"
        await assert.rejects emitDotted, expectedDotted

        emitInvalidName = -> flow.emit { name: "123-invalid" }
        await assert.rejects emitInvalidName,
          "cordoba: event.name must be a valid identifier without '.'"

        emitSpacedName = -> flow.emit { name: "bad name" }
        await assert.rejects emitSpacedName,
          "cordoba: event.name must be a valid identifier without '.'"

        emitDottedScope = ->
          flow.emit { scope: "bad.scope", name: "success" }
        await assert.rejects emitDottedScope,
          "cordoba: event.scope must be a valid identifier without '.'"

        emitEmptyScope = ->
          flow.emit { scope: "", name: "success" }
        await assert.rejects emitEmptyScope,
          "cordoba: event.scope must be a valid identifier without '.'"

        emitInvalidOrigin = ->
          flow.emit { name: "conflict", origin: "post add" }
        await assert.rejects emitInvalidOrigin,
          "cordoba: event.origin must be an object"

        chicagoEvents = [
          "bad-request"
          "unauthorized"
          "forbidden"
          "not-found"
          "method-not-allowed"
          "conflict"
          "unprocessable-entity"
          "bad-gateway"
          "internal-server-error"
          "error"
        ]
        for name in chicagoEvents
          result = await flow.emit { scope: "response", name }
          assert.equal result, undefined
      finally
        do flow.dispose
      return

  ]

runResilienceTests = ->
  test "Flow Navigator resilience, serialization & traversal", [

    test "serializes concurrent navigate calls FIFO without AbortError", ->
      order = []
      navigation = createNavigation "/posts"
      router = createRouteTable ( context ) ->
        await new Promise ( resolve ) -> setTimeout resolve, 15
        order.push "#{ context.data.name }:#{ context.bindings.post ? "" }"
        context

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation

      try
        await flow.start "/posts"
        order.length = 0

        await Promise.all [
          flow.navigate { name: "post view", bindings: { post: "p1" }}
          flow.navigate { name: "post view", bindings: { post: "p2" }}
          flow.navigate { name: "posts view" }
        ]

        assert.deepEqual order, [
          "post view:p1"
          "post view:p2"
          "posts view:"
        ]
        assert.equal flow.current.name, "posts view"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts"
      finally
        do flow.dispose

    test "failed first navigate in Promise.all does not poison queue", ->
      visited = []
      navigation = createNavigation "/posts"
      router = createRouteTable ( context ) ->
        await new Promise ( resolve ) -> setTimeout resolve, 10
        if context.bindings.post == "bad"
          throw new Error "boom in apply"
        visited.push context.bindings.post ? context.data.name
        context

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation

      try
        await flow.start "/posts"
        visited.length = 0

        results = await Promise.allSettled [
          flow.navigate { name: "post view", bindings: { post: "bad" }}
          flow.navigate { name: "post view", bindings: { post: "p2" }}
          flow.navigate { name: "posts view" }
        ]

        assert.equal results[ 0 ].status, "rejected"
        assert.equal results[ 0 ].reason.message, "boom in apply"
        assert.equal results[ 1 ].status, "fulfilled"
        assert.equal results[ 2 ].status, "fulfilled"
        assert.deepEqual visited, [ "p2", "posts view" ]
        assert.equal flow.current.name, "posts view"
      finally
        do flow.dispose

    test "clears $return on $global.failure after multi-hop onboard", ->
      authenticated = false
      navigation = createNavigation "/posts"
      router = createRouteTable undefined, protectedRoutes: [ "post edit" ]

      flow = undefined
      before = ( source ) ->
        for await context from source
          if ( !context.data.public ) && ( !authenticated )
            flow.emit
              name: "authenticate"
              destination:
                name: context.data.name
                bindings: context.bindings
          else
            yield context
        return

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation
        before: before

      try
        await flow.start "/posts"
        await flow.navigate { name: "post edit", bindings: { post: "p1" }}
        await waitMicrotasks()
        assert.equal flow.current.name, "connect"

        authenticated = true
        await flow.emit { name: "onboard" }
        assert.equal flow.current.name, "author add"

        await flow.emit { name: "failure" }
        assert.equal flow.current.name, "posts view"

        await flow.navigate { name: "connect" }
        await flow.emit { name: "success" }
        assert.equal flow.current.name, "posts view"
      finally
        do flow.dispose

    test "preserves $return on failure with no transition or preserve", ->
      authenticated = false
      navigation = createNavigation "/posts"
      router = createRouteTable undefined, protectedRoutes: [ "post add" ]

      flows =
        $global:
          authenticate:
            target: "connect"
            preserveDestination: true
        connect:
          success:
            target: "$return"
            fallback: "posts view"
            replace: true
          onboard:
            target: "author add"
            replace: true
          failure:
            target: "connect"
            preserveDestination: true
            replace: true
        "author add":
          success:
            target: "$return"
            fallback: "posts view"
            replace: true

      flow = undefined
      before = ( source ) ->
        for await context from source
          if ( !context.data.public ) && ( !authenticated )
            flow.emit
              name: "authenticate"
              destination:
                name: context.data.name
                bindings: context.bindings
          else
            yield context
        return

      flow = Flow.make
        flows: flows
        router: router
        navigation: navigation
        before: before

      try
        await flow.start "/posts"
        await flow.navigate { name: "post add" }
        await waitMicrotasks()
        assert.equal flow.current.name, "connect"

        await flow.emit { name: "failure" }
        assert.equal flow.current.name, "connect"

        authenticated = true
        await flow.emit { name: "onboard" }
        assert.equal flow.current.name, "author add"

        await flow.emit { name: "failure" }
        assert.equal flow.current.name, "author add"

        await flow.emit { name: "success" }
        assert.equal flow.current.name, "post add"
      finally
        do flow.dispose

    test "recovers pipeline after errors in before, after, query, link", ->
      failStage = undefined
      navigation = createNavigation "/posts"
      baseRouter = createRouteTable()

      router =
        query: ( target ) ->
          if failStage == "query-sync"
            throw new Error "query sync failed"
          if failStage == "query-async"
            await Promise.resolve()
            throw new Error "query async failed"
          await Promise.resolve ( baseRouter.query target )
        link: ( target ) ->
          if failStage == "link"
            throw new Error "link failed"
          baseRouter.link target

      before = ( source ) ->
        for await context from source
          if failStage == "before"
            await Promise.resolve()
            throw new Error "before failed"
          yield context
        return

      after = ( source ) ->
        for await context from source
          if failStage == "after"
            await Promise.resolve()
            throw new Error "after failed"
          yield context
        return

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation
        before: before
        after: after

      try
        await flow.start "/posts"
        assert.equal flow.current.name, "posts view"

        failStage = "before"
        await assert.rejects ( ->
          flow.navigate { name: "post view", bindings: { post: "p1" }}
        ), "before failed"

        failStage = undefined
        await flow.navigate { name: "post view", bindings: { post: "p1" }}
        assert.equal flow.current.name, "post view"
        assert.equal flow.current.bindings.post, "p1"

        failStage = "after"
        await assert.rejects ( ->
          flow.navigate { name: "post view", bindings: { post: "p2" }}
        ), "after failed"

        failStage = undefined
        await flow.navigate { name: "post view", bindings: { post: "p2" }}
        assert.equal flow.current.bindings.post, "p2"

        failStage = "query-sync"
        await assert.rejects ( ->
          flow.navigate { name: "posts view" }
        ), "query sync failed"

        failStage = "query-async"
        await assert.rejects ( ->
          flow.navigate { name: "posts view" }
        ), "query async failed"

        failStage = "link"
        await assert.rejects ( ->
          flow.navigate { name: "posts view" }
        ), "link failed"

        failStage = undefined
        await flow.navigate { name: "posts view" }
        assert.equal flow.current.name, "posts view"
      finally
        do flow.dispose

    test "syncs navigation.currentEntry when start(url) differs", ->
      visited = []
      navigation = createNavigation "/posts"
      router = createRouteTable ( context ) ->
        visited.push context.data.name
        context

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation

      try
        initialEntries = navigation.entries().length
        await flow.start "/connect"
        assert.equal flow.current.name, "connect"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/connect"
        assert.equal navigation.entries().length, initialEntries

        await ( navigation.navigate "https://central-park.test/posts" ).finished
        assert.equal flow.current.name, "posts view"
        assert.deepEqual visited, [ "connect", "posts view" ]
      finally
        do flow.dispose

    test "serializes rapid sequential emit() calls FIFO", ->
      applied = []
      navigation = createNavigation "/posts/p1"
      router = createRouteTable ( context ) ->
        await new Promise ( resolve ) -> setTimeout resolve, 10
        applied.push "#{ context.data.name }:#{ context.bindings.post ? "" }"
        context

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation

      try
        await flow.start "/posts/p1"
        applied.length = 0

        await Promise.all [
          flow.emit { scope: "comment-add", name: "success" }
          flow.emit { scope: "comment-remove", name: "success" }
          flow.emit { scope: "remove", name: "success" }
        ]

        assert.deepEqual applied, [
          "post view:p1"
          "post view:p1"
          "posts view:"
        ]
        assert.equal flow.current.name, "posts view"
      finally
        do flow.dispose

    test "repeats same-URL refresh and handles traverse back/forward", ->
      applies = []
      navigation = createNavigation "/posts"
      router = createRouteTable ( context ) ->
        applies.push context.url.pathname
        context

      flow = Flow.make
        flows: centralParkFlows
        router: router
        navigation: navigation

      try
        await flow.start "/posts"
        await flow.navigate { name: "post view", bindings: { post: "p1" }}
        entriesCount = navigation.entries().length
        assert.equal applies.length, 2

        await flow.navigate
          name: "post view"
          bindings: { post: "p1" }
        , { replace: true, refresh: true }
        await flow.navigate
          name: "post view"
          bindings: { post: "p1" }
        , { replace: true, refresh: true }
        assert.equal applies.length, 4
        assert.equal navigation.entries().length, entriesCount

        await ( do navigation.back ).finished
        assert.equal flow.current.name, "posts view"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts"

        await ( do navigation.forward ).finished
        assert.equal flow.current.name, "post view"
        assert.equal flow.current.bindings.post, "p1"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts/p1"
      finally
        do flow.dispose

    test "rolls back deferred optimistic event.origin unless navigated away", ->
      navigation = createNavigation "/posts/p1/edit"
      router = createRouteTable()
      flows =
        $global:
          "authenticate, unauthorized":
            target: "connect"
            preserveDestination: true
          "bad-gateway":
            target: "posts view"
        connect:
          success:
            target: "$return"
            fallback: "posts view"
            replace: true
        "post add":
          success:
            target: "post view"
            bindings:
              post: "$result.address"
          "bad-request, conflict, unprocessable-entity":
            target: "post add"
            replace: true
        "post edit":
          success:
            target: "post view"
            bindings:
              post: "$bindings.post"
          "conflict[operation='archive']":
            target: "posts view"
            replace: true
          "bad-request, conflict, unprocessable-entity":
            target: "post edit"
            bindings:
              post: "$bindings.post"
            replace: true

      flow = Flow.make
        flows: flows
        router: router
        navigation: navigation

      try
        await flow.start "/posts/p1/edit"
        assert.equal flow.current.name, "post edit"
        assert.equal flow.current.bindings.post, "p1"

        # Optimistically navigate to post view with a draft slug binding
        await flow.navigate
          name: "post view"
          bindings: { post: "draft-slug" }
        assert.equal flow.current.name, "post view"
        assert.equal flow.current.bindings.post, "draft-slug"

        # Deferred Chicago validation error restores origin route and bindings
        await flow.emit
          scope: "response"
          name: "unprocessable-entity"
          origin:
            route: "post edit"
            target: "post view"
            bindings: { post: "p1" }
        assert.equal flow.current.name, "post edit"
        assert.equal flow.current.bindings.post, "p1"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/posts/p1/edit"

        # Property selector specificity routes archive conflict to posts view
        await flow.navigate
          name: "post view"
          bindings: { post: "p1" }
        await flow.emit
          scope: "response"
          name: "conflict"
          operation: "archive"
          origin:
            route: "post edit"
            target: "post view"
            bindings: { post: "p1" }
        assert.equal flow.current.name, "posts view"

        # If the author already navigated elsewhere, stale origin is ignored
        await flow.navigate { name: "post add" }
        await flow.emit
          name: "success"
          result: { address: "temp-99" }
        assert.equal flow.current.name, "post view"

        await flow.navigate { name: "author add" }
        assert.equal flow.current.name, "author add"

        staleResult = await flow.emit
          scope: "response"
          name: "conflict"
          origin:
            route: "post add"
            target: "post view"
        assert.equal staleResult, undefined
        assert.equal flow.current.name, "author add"
        assert.equal navigation.currentEntry.url,
          "https://central-park.test/authors/add"
      finally
        do flow.dispose

    test "preserves or clears $return on Chicago bad-gateway events", ->
      authenticated = false
      navigation = createNavigation "/posts"
      router = createRouteTable undefined, protectedRoutes: [ "post edit" ]
      flows =
        $global:
          "authenticate, unauthorized":
            target: "connect"
            preserveDestination: true
          "bad-gateway":
            target: "posts view"
        connect:
          success:
            target: "$return"
            fallback: "posts view"
            replace: true
          onboard:
            target: "author add"
            replace: true
          "bad-gateway":
            target: "connect"
            preserveDestination: true
            replace: true
        "author add":
          success:
            target: "$return"
            fallback: "posts view"
            replace: true

      flow = undefined
      before = ( source ) ->
        for await context from source
          if ( !context.data.public ) && ( !authenticated )
            flow.emit
              name: "authenticate"
              destination:
                name: context.data.name
                bindings: context.bindings
          else
            yield context
        return

      flow = Flow.make
        flows: flows
        router: router
        navigation: navigation
        before: before

      try
        await flow.start "/posts"
        await flow.navigate { name: "post edit", bindings: { post: "p1" }}
        await waitMicrotasks()
        assert.equal flow.current.name, "connect"

        # connect.bad-gateway has preserveDestination: true -> keeps $return
        await flow.emit { scope: "response", name: "bad-gateway" }
        assert.equal flow.current.name, "connect"

        authenticated = true
        await flow.emit { name: "onboard" }
        assert.equal flow.current.name, "author add"

        # event.preserveDestination: true on $global.bad-gateway keeps $return
        await flow.emit
          scope: "response"
          name: "bad-gateway"
          preserveDestination: true
        assert.equal flow.current.name, "posts view"

        await flow.navigate { name: "connect" }
        await flow.emit { name: "success" }
        assert.equal flow.current.name, "post edit"
        assert.equal flow.current.bindings.post, "p1"

        # Without preserveDestination, $global.bad-gateway clears $return
        authenticated = false
        await flow.navigate { name: "post edit", bindings: { post: "p2" }}
        await waitMicrotasks()
        assert.equal flow.current.name, "connect"

        authenticated = true
        await flow.emit { name: "onboard" }
        assert.equal flow.current.name, "author add"

        await flow.emit { scope: "response", name: "bad-gateway" }
        assert.equal flow.current.name, "posts view"

        await flow.navigate { name: "connect" }
        await flow.emit { name: "success" }
        assert.equal flow.current.name, "posts view"
      finally
        do flow.dispose

  ]

export default ->
  test "Flow Navigator", [
    do runTransitionTests
    do runLifecycleNavigationTests
    do runBoundaryTests
    do runResilienceTests
  ]
