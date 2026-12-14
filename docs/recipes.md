# Recipes

## Declarative Flow Navigator (DOM-Free)

This recipe configures `Flow.make` with declarative `flows`, scoped event disambiguation (`<scope>.<event>`), and multi-step `$return` preservation across `connect` and `author add`.

```coffeescript
import { Flow } from "@dashkite/cordoba"
import { Navigation } from "@virtualstate/navigation"

flows =
  $global:
    authenticate:
      target: "connect"
      preserveDestination: true
    disconnect:
      target: "posts view"
      replace: true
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
  "post view":
    "remove.success":
      target: "posts view"
      replace: true
    "comment-add.success":
      target: "post view"
      bindings:
        post: "$bindings.post"
      replace: true

authenticated = false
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
  router: routeTable
  navigation: new Navigation baseURL: "https://app.test/posts"
  before: before

await flow.start "/posts"
```

Note that `before` invokes `flow.emit(...)` without `await` when redirecting and skips yielding `context`, allowing the current pipeline turn to finish before the flow transition starts.

## Chicago Event Selectors and Optimistic Origin Rollback

Flow tables support `@dashkite/reactive/event-selector` lists, property filters (`[operation='archive']`), and deferred optimistic rollback via `event.origin`. When an optimistic save navigates immediately from `"post edit"` to `"post view"` and the background request later emits a Chicago failure event carrying `origin: { route, target, bindings }`, Cordoba resolves `flows[origin.route]` with `origin.bindings`—unless the author has already moved on to an unrelated route.

```coffeescript
import { Flow } from "@dashkite/cordoba"
import { Navigation } from "@virtualstate/navigation"

flows =
  $global:
    "authenticate, unauthorized":
      target: "connect"
      preserveDestination: true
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
  router: routeTable
  navigation: new Navigation baseURL: "https://app.test/posts/p1/edit"

await flow.start "/posts/p1/edit"
await flow.navigate { name: "post view", bindings: { post: "draft-slug" }}

# Rolls back to /posts/p1/edit using origin.bindings when still on post view
await flow.emit
  scope: "response"
  name: "unprocessable-entity"
  origin:
    route: "post edit"
    target: "post view"
    bindings: { post: "p1" }
```

## Basic Setup with Monterey

In browser applications using `@dashkite/monterey`, register the Monterey instance under `"application"` and call `Router.run`:

```coffeescript
import Registry from "@dashkite/registry"
import Monterey from "@dashkite/monterey"
import Router from "@dashkite/cordoba"

pages = Monterey.make()

pages.add "/",
  name: "home"
  apply: ( context ) ->
    context

Registry.set "application", pages

handle = await Router.run()
```

## Standalone Setup Without Monterey

Pass any custom `{ query, link }` route adapter directly to `Router.run` (or register it under `"application"`):

```coffeescript
import Router from "@dashkite/cordoba"

router =
  query: ( url ) ->
    match = customTree.match url.pathname
    if match?
      data: { name: match.name }
      bindings: match.params
  link: ({ name, bindings }) ->
    customTree.resolve name, bindings

handle = await Router.run { router }
```

## Authorizing Access with Middleware

Use the `before` reactor alongside `handle.navigate` or `handle.emit` to intercept protected routes:

```coffeescript
import Router from "@dashkite/cordoba"

handle = undefined

before = ( source ) ->
  for await context from source
    if checkAuthorization context.data, context.connected
      yield context
    else
      handle.navigate { name: "connect" }
  return

handle = await Router.run { before }
```

## Handling Post-Render Side Effects

Use the `after` reactor to execute side effects after `Page.go` (`data.apply`) finishes:

```coffeescript
import Router from "@dashkite/cordoba"

after = ( source ) ->
  for await context from source
    recordTelemetry context.url.pathname, context.data.name
    yield context
  return

await Router.run { after }
```
