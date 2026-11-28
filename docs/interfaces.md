# Interfaces

This document specifies the public programmatic interfaces, internal subsystem contracts, and boundary evolution guarantees for `@dashkite/cordoba`. For architectural rationale and lifecycle diagrams, read [Design](design.md). For usage examples, read [Reference](reference.md) and [Recipes](recipes.md).

---

## 1. Public Interface

Public entrypoints are exported from `@dashkite/cordoba` (`src/index.coffee`) and `@dashkite/cordoba/flow` (`src/flow.coffee`). Callers at these boundaries are untrusted; public entrypoints validate configuration and event preconditions and fail fast with `TypeError` or `Error` on malformed inputs or invalid state.

### Exports

- `@dashkite/cordoba`: default export `Router`; named exports `{ Router, Flow }`.
- `@dashkite/cordoba/flow`: default export `Flow`; named exports `{ Flow, Navigate }`.

### `Router.run`

$$Router.run :: ApplicationOptions? \dashrightarrow Promise\langle RouterHandle \rangle$$

Initializes and starts the reactive routing pipeline, registers the `"presence"` `Topic` in `@dashkite/registry`, attaches `Navigate.bridge` to `navigation`, and performs the optional initial navigation.

#### `ApplicationOptions`

| Property | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `router` | `RouteAdapter` | No | Route table `{ query, link }`; defaults to `await Registry.get("application")`. |
| `flows` | `FlowMap` | No | Declarative lifecycle transition map keyed by route name and `"$global"`; defaults to `{}`. |
| `navigation` | `Navigation` | No | Navigation API instance; defaults to `globalThis.navigation`. |
| `before` | `ReactorFn` | No | Async generator middleware executed after `Session.before` and before `Page.go`; defaults to `identity`. |
| `after` | `ReactorFn` | No | Async generator middleware executed after `Session.after`; defaults to `identity`. |
| `initialTarget` | `string \| URL \| RouteTarget \| false` | No | Initial route or URL to activate on start; pass `false` to skip initial navigation. |
| `onDisconnect` | `(event) => Promise<void> \| void` | No | Optional cleanup hook invoked when a `"disconnect"` lifecycle event is emitted. |
| `identity` | `string \| (() => string \| undefined)` | No | Identity string or accessor supplied to `$identity` binding resolution. |

#### `RouterHandle`

| Member | Signature | Description |
| :--- | :--- | :--- |
| `emit` | $emit :: LifecycleEvent \dashrightarrow Promise\langle void \rangle$ | Emits a lifecycle event onto the Flow Navigator channel. |
| `navigate` | $navigate :: (RouteTarget, NavigateOptions?) \dashrightarrow Promise\langle void \rangle$ | Navigates programmatically to `{ name, bindings }`. |
| `dispose` | $dispose :: () \to void$ | Idempotently unsubscribes `Router`'s `presence` listener and disposes `flow`. |
| `flow` | `FlowHandle` | Underlying Flow Navigator instance created by `Flow.make`. |
| `presence` | `Topic` | Shared `@dashkite/reactive/topic` registered under `"presence"`. |

**Preconditions & Failures**:
- Throws `TypeError("cordoba: application must be an object")` if `application` is provided and is not a plain object.
- Delegates `router` and `flows` validation to `Flow.make`.

---

### `Flow.make`

$$Flow.make :: FlowOptions \to FlowHandle$$

Constructs a DOM-free Flow Navigator instance backed by `@dashkite/reactive` (`Channel`, `EventReactor`, `event-selector`) and `@dashkite/river` without requiring `window`, `document`, or `@dashkite/registry`.

#### `FlowOptions`

| Property | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `flows` | `FlowMap` | Yes | Map of route names and `"$global"` to lifecycle transition tables. |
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
| `emit` | $emit :: LifecycleEvent \dashrightarrow Promise\langle void \rangle$ | Validates `{ scope?, name }` against `lifecycleEvents`, publishes `{ scope?, name, preserveDestination?, destination?, route?, bindings?, result?, actor?, data?, identity? }` to `EventReactor`, and resolves once the resulting transition and navigation complete. |
| `navigate` | $navigate :: (RouteTarget, NavigateOptions?) \dashrightarrow Promise\langle void \rangle$ | Resolves `{ name, bindings }` via `router.link` and executes FIFO-serialized navigation via `navigation.navigate(url, { history, info })` (or directly on the internal channel when `navigation` is omitted). |
| `dispose` | $dispose :: () \to void$ | Idempotently aborts `Navigate.bridge` listeners and closes `events` and `navigations` channels. |
| `current` | `RouteSnapshot \| undefined` | Read-only getter returning `{ name, bindings, url, data }` of the active rendered route. |

**Preconditions & Failures**:
- Throws `TypeError` if `options` or `options.flows` is not a plain object, if `options.router` lacks `query` or `link` functions, or if optional `before`/`after`/`onDisconnect` are non-functions.
- `start`, `emit`, and `navigate` fail fast with `Error("cordoba: flow navigator has been disposed")` after `dispose()`.
- `emit` throws `TypeError("cordoba: event.name must be a non-empty string")` when `event?.name` is missing or blank, `TypeError("cordoba: event.name must not contain '.' (use { scope, name } instead)")` on dotted `event.name`, `TypeError("cordoba: unknown lifecycle event ...")` when `event.name` is not one of `authenticate | onboard | success | failure | cancel | disconnect`, and `TypeError("cordoba: event.scope must be a valid identifier without '.'")` when `event.scope` is provided and does not match `/^[a-zA-Z][\w\-]*$/`.
- `navigate` throws `TypeError("cordoba: target.name must be a non-empty string")` for malformed targets and `Error("cordoba: unable to link route ...")` if `router.link` returns nullish.
- Resolving `"$return"` without a saved destination and without `transition.fallback` rejects with `Error("cordoba: $return has no saved destination and no fallback")`.

---

### `Flow.resolveTransition`

$$Flow.resolveTransition :: (FlowMap, string?, LifecycleEvent) \to Transition \mid undefined$$

Selects at most one transition descriptor using strict four-step precedence:
1. `flows[routeName]["<scope>.<name>"]` (when `event.scope` is non-empty)
2. `flows[routeName]["<name>"]`
3. `flows.$global["<scope>.<name>"]` (when `event.scope` is non-empty)
4. `flows.$global["<name>"]`

**Preconditions & Failures**:
- Throws `TypeError` if `flows` is not a plain object, if `event?.name` is not a non-empty string, or if `event.name` contains `'.'` (callers must pass `{ scope, name }`).

---

### `Flow.resolveBindings`

$$Flow.resolveBindings :: (TemplateBindings?, BindingContext?) \to Record\langle string, unknown \rangle$$

Evaluates declarative transition binding templates against `{ bindings, result, actor, data, identity }`:
- `"$bindings.<path>"`, `"$result.<path>"`, `"$actor.<path>"`, `"$data.<path>"` via `@dashkite/joy/object` `getx`
- `"$identity"` returning `context.identity`
- Non-`$` strings and non-string literals passed through unchanged

**Preconditions & Failures**:
- Throws `TypeError` if `templateBindings` is defined and not a plain object.
- Throws `Error("cordoba: unknown binding expression ...")` for unrecognized `$<root>` prefixes.

---

## 2. Internal Subsystem Contracts

Internal components assume validated inputs from `Flow.make` and `Router.run`:

- **`Navigate.navigable`** ($Navigate.navigable :: NavigateEvent \to boolean$): Accepts interceptable non-hash, non-download, non-form `"push"`, `"replace"`, and `"traverse"` navigation events.
- **`Navigate.bridge`** ($Navigate.bridge :: BridgeOptions \to void$): Attaches a `navigate` listener on `navigation`, detaches via `AbortSignal` (`signal.addEventListener("abort", ...)`), and intercepts navigations when the destination URL differs from `currentEntry.url` **or** `event.info?.refresh` is truthy, awaiting pipeline completion inside `event.intercept({ handler })`.
- **Navigation Pipeline (`track -> Page.find -> before -> Page.go -> after`)**: `Flow.navigate` (and `startFlow`'s `"replace"` URL sync) serializes navigation calls FIFO through a `Promise.allSettled`-backed tail queue plus a bounded active-transition wait so concurrent calls never trigger `AbortError` collisions and failed navigations do not poison subsequent calls. `Page.find` awaits `router.query` and `router.link`; `Page.go` updates `current` only after `before` yields `context` and catches route `apply` errors; and a `runPipeline` recovery loop catches in-flight errors from `Page.find`, `before`, or `after` to reject only the active navigation's deferred without terminating subsequent navigations.
- **Return Target Lifecycle**: Setting `preserveDestination: true` on either the matched transition (`transition.preserveDestination`) or the emitted lifecycle event (`event.preserveDestination`) captures `event.destination`, `{ name: event.route, bindings: event.bindings }`, or `current` (skipping self-overwrite when `candidate.name == transition.target`). Saved `$return` survives intermediate `onboard` transitions and in-page `failure` retries (when no `failure` transition runs or when `preserveDestination: true` is set on the `failure` transition or event), and is popped when `target == "$return"` or cleared on `"cancel"`, `"disconnect"`, and `"failure"` transitions without `preserveDestination: true`.

---

## 3. Boundary Evolution (Contract Triad)

Any change to `@dashkite/cordoba`'s exported signatures, transition precedence, `$return` semantics, or `RouterHandle` shape requires keeping three artifacts synchronized:
1. **Implementation**: `src/flow.coffee` and `src/index.coffee` (with both `browser` and `node` targets built and exported in `package.json`).
2. **Documentation**: `docs/interfaces.md`, `docs/design.md`, and `docs/reference.md`.
3. **Tests**: Zero-mock `@dashkite/amen` verification in `test/` exercising real `@virtualstate/navigation` `Navigation` instances and real `@dashkite/reactive` / `@dashkite/river` / `@dashkite/registry` primitives.
