# Reference

For formal boundary contracts and error conditions, read [Interfaces](interfaces.md). For architectural background, read [Design](design.md).

## Concepts and Interfaces

Cordoba processes navigation, lifecycle, and Chicago Event Protocol events using pipelines of asynchronous generator functions (*reactors*) and `@dashkite/reactive` channels. It pairs with any route table implementing `query(target)` and `link({ name, bindings })` (such as `@dashkite/monterey` in the browser or a path-template table in Node.js).

### The Route Adapter

A route adapter supplies two methods:
- `query(target)` ($\to \{ \text{data}, \text{bindings} \} \mid \text{undefined}$): Matches a URL or target string against registered routes and returns `{ data, bindings }` (where `data.name` identifies the route and optional `data.apply(context)` executes route rendering).
- `link({ name, bindings })` ($\to \text{URL} \mid \text{string} \mid \text{undefined}$): Generates a URL or path from a route name and parameter bindings.

In legacy `Router.run` usage without an explicit `router` option, Cordoba retrieves this adapter from `@dashkite/registry` under `"application"`.

### The Pipeline Context

As the router processes navigation events, it passes a context object through the middleware pipeline:
- `url`: Resolved `URL` instance for the target route.
- `data`: Route metadata (`name`, `public`, `apply`, etc.).
- `bindings`: Parameters extracted from the URL by `router.query`.
- `connected` *(when started via `Router.run`)*: Boolean indicating active session state from the `"presence"` `Topic`.
- `connecting` *(when started via `Router.run`)*: Boolean indicating an active `"connect"` transition before `"connect"` or `"disconnect"` is published on `"presence"`.

## `Flow`

The `Flow` namespace (`import { Flow } from "@dashkite/cordoba"` or `import Flow from "@dashkite/cordoba/flow"`) provides the DOM-free Flow Navigator.

### `Flow.make`

$Flow.make: options \to handle$

Creates a Flow Navigator configured with `{ flows, router, navigation?, before?, after?, onDisconnect?, identity? }`. Returns `{ start, emit, navigate, dispose, current }`:

- `start(initialTarget?)` ($\dashrightarrow promise$): Starts the `EventReactor` and navigation pipelines, attaches `Navigate.bridge`, and navigates to `initialTarget` (unless `initialTarget == false`), syncing `navigation.currentEntry.url` via `"replace"` when a string/URL `initialTarget` differs from `currentEntry.url`.
- `emit(event)` ($\dashrightarrow promise$): Validates `{ scope?, name, origin? }` against `/^[a-zA-Z][\w\-]*$/` (rejecting dotted `event.name` while accepting lifecycle events and Chicago Event Protocol semantic events such as `bad-request`, `unauthorized`, `forbidden`, `not-found`, `method-not-allowed`, `conflict`, `unprocessable-entity`, `bad-gateway`, `internal-server-error`, and `error`), publishes `{ scope?, name, origin?, preserveDestination?, destination?, route?, bindings?, result?, actor?, data?, identity?, ... }`, and resolves after any matching flow transition completes.
- `navigate(target, options?)` ($\dashrightarrow promise$): Navigates to `{ name, bindings }` with optional `{ replace = false, refresh = false }`.
- `dispose()` ($\to \emptyset$): Idempotently removes navigation listeners and closes internal channels.
- `current`: Read-only getter returning `{ name, bindings, url, data }` for the active rendered route.

### `Flow.isValidSelector`

$Flow.isValidSelector: pattern \to valid$

Returns `true` when `pattern` is a valid Reactive event selector or comma-separated selector list (`name`, `scope.name`, `*.name`, `scope.*`, `*`, `!` negation, and `[prop]`, `[!prop]`, `[prop='val']`, `[prop="val"]` property predicates), and `false` for non-strings, empty strings, empty comma segments, unbalanced quotes or brackets, unsupported `&` / `|` binary operators outside quotes, or malformed tokens.

#### Example

```coffeescript
import assert from "@dashkite/assert"
import { Flow } from "@dashkite/cordoba"

assert Flow.isValidSelector "bad-request, conflict, unprocessable-entity"
assert Flow.isValidSelector "response.conflict[operation='edit']"
assert.equal ( Flow.isValidSelector "conflict & bad-request" ), false
assert.equal ( Flow.isValidSelector "conflict[operation" ), false
```

### `Flow.resolveTransition`

$Flow.resolveTransition: flows, route, event \to transition$

Resolves at most one transition descriptor for `(route, event)` using `@dashkite/reactive/event-selector`:

1. **Stale Origin Check**: If `event.origin?.route` and `event.origin?.target` are non-empty strings and `route` is a non-empty string differing from both `event.origin.target` and `event.origin.route`, returns `undefined`.
2. **Route Scope Order**: Searches `flows[event.origin.route]` (when present), then `flows[route]` (when different), then `flows.$global`.
3. **Selector Specificity**: Within a scope's `flowMap`, evaluates top-level comma-separated clauses and selects the matching entry with the highest specificity score (`+4` concrete non-negated scope, `+2` concrete non-negated name, `+1` property predicate `[...]`), breaking ties by declaration order.

#### Example

```coffeescript
import assert from "@dashkite/assert"
import { Flow } from "@dashkite/cordoba"

flows =
  $global:
    "bad-gateway": { target: "connect" }
  "post edit":
    success: { target: "post view" }
    "remove.success": { target: "posts view", replace: true }
    "bad-request, conflict, unprocessable-entity":
      target: "post edit"
      replace: true

matched = Flow.resolveTransition flows, "post view",
  scope: "response"
  name: "conflict"
  origin:
    route: "post edit"
    target: "post view"

assert.equal matched.target, "post edit"
```

### `Flow.resolveBindings`

$Flow.resolveBindings: templates, context \to bindings$

Evaluates transition `bindings` templates supporting `$bindings.*`, `$result.*`, `$actor.*`, `$data.*`, `$identity`, and literals, throwing on unknown `$<root>` prefixes.

## `Router`

### `Router.run`

$Router.run: application \dashrightarrow handle$

Initializes and starts the routing pipeline with backward-compatible `Session.before` / `Session.after` hooks and the global `"presence"` `Topic` registered in `@dashkite/registry`, delegating navigation and optional declarative `flows` to `Flow.make`.

Accepts `{ router?, flows?, navigation?, before?, after?, initialTarget?, onDisconnect?, identity? }` and resolves to `{ emit, navigate, dispose, flow, presence }`.

#### Example

```coffeescript
import Router from "@dashkite/cordoba"
import Registry from "@dashkite/registry"
import assert from "@dashkite/assert"
import { Navigation } from "@virtualstate/navigation"

Registry.set "application",
  query: -> { data: { name: "home" }, bindings: {} }
  link: -> "/"

before = ( source ) ->
  for await context from source
    yield context
  return

handle = await Router.run
  before: before
  navigation: new Navigation baseURL: "https://app.test/"
  initialTarget: "/"

assert.equal handle.flow.current.name, "home"
do handle.dispose
```
