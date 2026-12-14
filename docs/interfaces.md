# Cordoba Interfaces

This document specifies the public programmatic interfaces, internal subsystem contracts, and boundary evolution guarantees for `@dashkite/cordoba`. For architectural rationale and lifecycle flows, read [Design](design.md). For detailed signatures and usage examples, read [Reference](reference.md) and [Recipes](recipes.md).

## Public Interface

Public entrypoints are exported from `@dashkite/cordoba` (`src/index.coffee`) and `@dashkite/cordoba/flow` (`src/flow.coffee`). Callers at these boundaries are untrusted; public entrypoints validate configuration, selector patterns, and event preconditions, failing fast with `TypeError` or `Error` on malformed inputs or invalid state.

### Exports

- `@dashkite/cordoba`: default export [`Router`](reference.md#router); named exports `{ Router, Flow }`.
- `@dashkite/cordoba/flow`: default export [`Flow`](reference.md#flow); named exports `{ Flow, Navigate }`.

### [`Router.run`](reference.md#routerrun)

$$Router.run :: ApplicationOptions? \dashrightarrow Promise\langle RouterHandle \rangle$$

Initializes and starts the reactive routing pipeline, registers the `"presence"` `Topic` in `@dashkite/registry`, attaches `Navigate.bridge` to `navigation`, and performs the optional initial navigation.

#### `ApplicationOptions`

| Property | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `router` | `RouteAdapter` | No | Route table `{ query, link }`; defaults to `await Registry.get("application")`. |
| `flows` | `FlowMap` | No | Declarative Reactive selector transition map keyed by route name and `"$global"`; defaults to `{}`. |
| `navigation` | `Navigation` | No | Navigation API instance; defaults to `globalThis.navigation`. |
| `before` | `ReactorFn` | No | Async generator middleware executed after `Session.before` and before `Page.go`; defaults to `identity`. |
| `after` | `ReactorFn` | No | Async generator middleware executed after `Session.after`; defaults to `identity`. |
| `initialTarget` | `string \| URL \| RouteTarget \| false` | No | Initial route or URL to activate on start; pass `false` to skip initial navigation. |
| `onDisconnect` | `(event) => Promise<void> \| void` | No | Optional cleanup hook invoked when a `"disconnect"` lifecycle event is emitted. |
| `identity` | `string \| (() => string \| undefined)` | No | Identity string or accessor supplied to `$identity` binding resolution. |

#### `RouterHandle`

| Member | Signature | Description |
| :--- | :--- | :--- |
| `emit` | $emit :: FlowEvent \dashrightarrow Promise\langle void \rangle$ | Emits a lifecycle or Chicago protocol event onto the Flow Navigator channel. |
| `navigate` | $navigate :: (RouteTarget, NavigateOptions?) \dashrightarrow Promise\langle void \rangle$ | Navigates programmatically to `{ name, bindings }`. |
| `dispose` | $dispose :: () \to void$ | Idempotently unsubscribes `Router`'s `presence` listener and disposes `flow`. |
| `flow` | `FlowHandle` | Underlying Flow Navigator instance created by `Flow.make`. |
| `presence` | `Topic` | Shared `@dashkite/reactive/topic` registered under `"presence"`. |

**Preconditions & Failures**:
- Throws `TypeError("cordoba: application must be an object")` if `application` is provided and is not a plain object.
- Delegates `router` and `flows` validation to `Flow.make`.

### [`Flow.make`](reference.md#flowmake)

$$Flow.make :: FlowOptions \to FlowHandle$$

Constructs a DOM-free Flow Navigator instance backed by `@dashkite/reactive` (`Channel`, `EventReactor`, `event-selector`) and `@dashkite/river` without requiring `window`, `document`, or `@dashkite/registry`.

#### `FlowOptions`

| Property | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `flows` | `FlowMap` | Yes | Map of route names and `"$global"` to Reactive selector transition tables. |
| `router` | `RouteAdapter` | Yes | Object implementing synchronous/async `query(url)` and `link({ name, bindings })`. |
| `navigation` | `Navigation` | No | Navigation API target; defaults to `globalThis.navigation` (when present). |
| `before` | `ReactorFn` | No | Pre-render async generator middleware; defaults to `identity`. |
| `after` | `ReactorFn` | No | Post-render async generator middleware; defaults to `identity`. |
| `onDisconnect` | `(event) => Promise<void> \| void` | No | Hook invoked during `"disconnect"` handling before transition navigation. |
| `identity` | `string \| (() => string \| undefined)` | No | Identity value or provider for `$identity` expression evaluation. |

#### `FlowHandle`

| Member | Signature | Description |
| :--- | :--- | :--- |
| `start` | $start :: InitialTarget? \dashrightarrow Promise\langle void \rangle$ | Starts the event and navigation pipelines, loads `@virtualstate/navigation/polyfill` in browsers if needed, attaches `Navigate.bridge`, and optionally navigates to `initialTarget` (synchronizing `navigation.currentEntry.url` via `"replace"` when a string/URL `initialTarget` differs from `currentEntry.url`). |
| `emit` | $emit :: FlowEvent \dashrightarrow Promise\langle void \rangle$ | Validates `{ scope?, name, origin? }` against `/^[a-zA-Z][\w\-]*$/`, publishes `{ scope?, name, origin?, preserveDestination?, destination?, route?, bindings?, result?, actor?, data?, identity?, ... }` to `EventReactor`, and resolves once the resulting transition and navigation complete. |
| `navigate` | $navigate :: (RouteTarget, NavigateOptions?) \dashrightarrow Promise\langle void \rangle$ | Resolves `{ name, bindings }` via `router.link` and executes FIFO-serialized navigation via `navigation.navigate(url, { history, info })` (or directly on the internal channel when `navigation` is omitted). |
| `dispose` | $dispose :: () \to void$ | Idempotently aborts `Navigate.bridge` listeners and closes `events` and `navigations` channels. |
| `current` | `RouteSnapshot \| undefined` | Read-only getter returning `{ name, bindings, url, data }` of the active rendered route. |

**Preconditions & Failures**:
- Throws `TypeError` if `options` or `options.flows` is not a plain object, if any route flow table in `options.flows` contains an invalid Reactive selector key (`TypeError("cordoba: invalid event selector ...")`), if `options.router` lacks `query` or `link` functions, or if optional `before`/`after`/`onDisconnect` are non-functions.
- `start`, `emit`, and `navigate` fail fast with `Error("cordoba: flow navigator has been disposed")` after `dispose()`.
- `emit` throws `TypeError("cordoba: event.name must be a non-empty string")` when `event?.name` is missing or blank, `TypeError("cordoba: event.name must not contain '.' (use { scope, name } instead)")` on dotted `event.name`, `TypeError("cordoba: event.name must be a valid identifier without '.'")` when `event.name` does not match `/^[a-zA-Z][\w\-]*$/`, `TypeError("cordoba: event.scope must be a valid identifier without '.'")` when `event.scope` is provided and does not match `/^[a-zA-Z][\w\-]*$/`, and `TypeError("cordoba: event.origin must be an object")` when `event.origin` is provided and is not a plain object. All valid identifier names—including lifecycle events (`authenticate`, `onboard`, `success`, `failure`, `cancel`, `disconnect`) and Chicago Event Protocol semantic events (`bad-request`, `unauthorized`, `forbidden`, `not-found`, `method-not-allowed`, `conflict`, `unprocessable-entity`, `bad-gateway`, `internal-server-error`, `error`)—are accepted.
- `navigate` throws `TypeError("cordoba: target.name must be a non-empty string")` for malformed targets and `Error("cordoba: unable to link route ...")` if `router.link` returns nullish.
- Resolving `"$return"` without a saved destination and without `transition.fallback` rejects with `Error("cordoba: $return has no saved destination and no fallback")`.

### [`Flow.isValidSelector`](reference.md#flowisvalidselector)

$$Flow.isValidSelector :: unknown \to boolean$$

Validates whether a candidate selector key is a well-formed `@dashkite/reactive/event-selector` pattern list supported by `Flow`. Returns `true` for non-empty single-line strings whose top-level comma-separated clauses parse and evaluate cleanly (`name`, `scope.name`, `*.name`, `scope.*`, `*`, `!` negation, and `[prop]`, `[!prop]`, `[prop='val']`, `[prop="val"]` property filters), and `false` for non-strings, blank strings, empty comma segments, unbalanced brackets or quotes, unsupported `&` / `|` binary operators outside quotes, or malformed tokens.

### [`Flow.resolveTransition`](reference.md#flowresolvetransition)

$$Flow.resolveTransition :: (FlowMap, string?, FlowEvent) \to Transition \mid undefined$$

Selects at most one transition descriptor using origin-aware route scope ordering and Reactive selector specificity:
1. **Stale Origin Guard**: When `event.origin?.route` and `event.origin?.target` are non-empty strings and `routeName` is a non-empty string that differs from both `event.origin.target` and `event.origin.route`, returns `undefined` so a delayed background response never hijacks an unrelated route.
2. **Scope Precedence**: Searches `flows[event.origin.route]` (when `event.origin?.route` is a non-empty string), then `flows[routeName]` (when `routeName` is non-empty and differs from `event.origin?.route`), then `flows.$global`. The first scope with at least one matching selector wins.
3. **Specificity Precedence Within a Scope**: Evaluates every `[ pattern, transition ]` entry via `@dashkite/reactive/event-selector` across top-level comma-separated clauses, scoring each matching clause by concrete non-negated scope (`+4`), concrete non-negated name (`+2`), and property predicate `[...]` (`+1`), and selecting the entry with the highest score (breaking ties in favor of earlier declaration order).

**Preconditions & Failures**:
- Throws `TypeError` if `flows` is not a plain object, if `event?.name` is missing/blank, contains `'.'`, or fails `/^[a-zA-Z][\w\-]*$/`, if `event.scope` fails `/^[a-zA-Z][\w\-]*$/`, if `event.origin` is defined and not a plain object, or if an evaluated `flowMap` contains an invalid selector key.

### [`Flow.resolveBindings`](reference.md#flowresolvebindings)

$$Flow.resolveBindings :: (TemplateBindings?, BindingContext?) \to Record\langle string, unknown \rangle$$

Evaluates declarative transition binding templates against `{ bindings, result, actor, data, identity }`:
- `"$bindings.<path>"`, `"$result.<path>"`, `"$actor.<path>"`, `"$data.<path>"` via `@dashkite/joy/object` `getx`
- `"$identity"` returning `context.identity`
- Non-`$` strings and non-string literals passed through unchanged

**Preconditions & Failures**:
- Throws `TypeError` if `templateBindings` is defined and not a plain object.
- Throws `Error("cordoba: unknown binding expression ...")` for unrecognized `$<root>` prefixes.

## Internal Interfaces

Internal components assume validated inputs from `Flow.make` and `Router.run` and operate on contract trust:

- **`Navigate.navigable`** ($Navigate.navigable :: NavigateEvent \to boolean$): Accepts interceptable non-hash, non-download, non-form `"push"`, `"replace"`, and `"traverse"` navigation events.
- **`Navigate.bridge`** ($Navigate.bridge :: BridgeOptions \to void$): Attaches a `navigate` listener on `navigation`, detaches via `AbortSignal` (`signal.addEventListener("abort", ...)`), and intercepts navigations when the destination URL differs from `currentEntry.url` **or** `event.info?.refresh` is truthy, awaiting pipeline completion inside `event.intercept({ handler })`.
- **Navigation Pipeline (`track -> Page.find -> before -> Page.go -> after`)**: `Flow.navigate` (and `startFlow`'s `"replace"` URL sync) serializes navigation calls FIFO through a `Promise.allSettled`-backed tail queue plus a bounded active-transition wait so concurrent calls never trigger `AbortError` collisions and failed navigations do not poison subsequent calls. `Page.find` awaits `router.query` and `router.link`; `Page.go` updates `current` only after `before` yields `context` and catches route `apply` errors; and a `runPipeline` recovery loop catches in-flight errors from `Page.find`, `before`, or `after` to reject only the active navigation's deferred without terminating subsequent navigations.
- **Origin Context & Return Target Lifecycle**: Deferred events carrying `event.origin` (`{ route, target?, bindings? }`) merge `event.origin.bindings` with `current?.bindings` and `event.bindings` so `$bindings.*` templates on `flows[event.origin.route]` resolve accurately after an optimistic transition. Setting `preserveDestination: true` on either the matched transition (`transition.preserveDestination`) or the emitted event (`event.preserveDestination`) captures `event.destination`, `{ name: event.route, bindings: event.bindings }`, `{ name: event.origin.route, bindings: event.origin.bindings }`, or `current` (skipping self-overwrite when `candidate.name == transition.target` and keeping an existing saved `$return` across multi-hop error recovery when no explicit candidate is provided). Saved `$return` survives intermediate `onboard` transitions and in-page error retries (when no transition runs or when `preserveDestination: true` is set on the transition or event), and is popped when `target == "$return"` or cleared on `"cancel"`, `"disconnect"`, and any error transition (`!(event.name in [ "authenticate", "onboard", "success", "cancel", "disconnect" ])`, including `"failure"`, `"bad-gateway"`, `"conflict"`, etc.) that navigates without `preserveDestination: true`.

## Boundary Evolution

Any change to `@dashkite/cordoba`'s exported signatures, selector matching or specificity precedence, `event.origin` optimistic resolution, `$return` semantics, or `RouterHandle` shape requires keeping the Contract Triad synchronized in lockstep:
1. **Implementation**: `src/flow.coffee` and `src/index.coffee` (with both `browser` and `node` targets built and exported in `package.json`).
2. **Documentation**: `docs/interfaces.md`, `docs/design.md`, and `docs/reference.md`.
3. **Tests**: Zero-mock `@dashkite/amen` verification in `test/` exercising real `@virtualstate/navigation` `Navigation` instances and real `@dashkite/reactive`, `@dashkite/river`, and `@dashkite/registry` primitives.
