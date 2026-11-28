# Reference

For formal boundary contracts and error conditions, read [Interfaces](interfaces.md). For architectural background, read [Design](design.md).

## Concepts and Interfaces

Cordoba processes navigation and lifecycle events using pipelines of asynchronous generator functions (*reactors*) and `@dashkite/reactive` channels. It pairs with any route table implementing `query(target)` and `link({ name, bindings })` (such as `@dashkite/monterey` in the browser or a path-template table in Node.js).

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

---

## `Flow`

The `Flow` namespace (`import { Flow } from "@dashkite/cordoba"` or `import Flow from "@dashkite/cordoba/flow"`) provides the DOM-free Flow Navigator.

### `Flow.make`

$$Flow.make :: FlowOptions \to FlowHandle$$

Creates a Flow Navigator configured with `{ flows, router, navigation?, before?, after?, onDisconnect?, identity? }`. Returns `{ start, emit, navigate, dispose, current }`:

- `start(initialTarget?)` ($\dashrightarrow Promise\langle void \rangle$): Starts the `EventReactor` and navigation pipelines, attaches `Navigate.bridge`, and navigates to `initialTarget` (unless `initialTarget == false`), syncing `navigation.currentEntry.url` via `"replace"` when a string/URL `initialTarget` differs from `currentEntry.url`.
- `emit(event)` ($\dashrightarrow Promise\langle void \rangle$): Validates `{ scope?, name }` against `lifecycleEvents` and `scopePattern` (`/^[a-zA-Z][\w\-]*$/`, rejecting dotted `event.name`), publishes `{ scope?, name, preserveDestination?, destination?, route?, bindings?, result?, actor?, data?, identity? }`, and resolves after the matching flow transition completes.
- `navigate(target, options?)` ($\dashrightarrow Promise\langle void \rangle$): Navigates to `{ name, bindings }` with optional `{ replace = false, refresh = false }`.
- `dispose()` ($\to void$): Idempotently removes navigation listeners and closes internal channels.
- `current`: Read-only getter returning `{ name, bindings, url, data }` for the active rendered route.

### `Flow.resolveTransition`

$$Flow.resolveTransition :: (FlowMap, string?, LifecycleEvent) \to Transition \mid undefined$$

Resolves a transition descriptor for `(routeName, event)` in strict precedence:
1. `flows[routeName]["<scope>.<name>"]`
2. `flows[routeName]["<name>"]`
3. `flows.$global["<scope>.<name>"]`
4. `flows.$global["<name>"]`

### `Flow.resolveBindings`

$$Flow.resolveBindings :: (TemplateBindings?, BindingContext?) \to Record\langle string, unknown \rangle$$

Evaluates transition `bindings` templates supporting `$bindings.*`, `$result.*`, `$actor.*`, `$data.*`, `$identity`, and literals, throwing on unknown `$<root>` prefixes.

---

## `Router`

### `Router.run`

$$Router.run :: ApplicationOptions? \dashrightarrow Promise\langle RouterHandle \rangle$$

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
