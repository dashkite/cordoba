# Cordoba Design

This document describes the architecture of `@dashkite/cordoba`, a DOM-free reactive Navigation API router and declarative Flow Navigator. For formal function signatures and boundary contracts, read [Interfaces](interfaces.md).

## 1. Design Objectives

Cordoba separates **URL resolution** (owned by an injected route adapter such as `@dashkite/monterey`) from **application flow transitions** (owned by Cordoba's `Flow` navigator).

1. **DOM-Free & HTTP-Free Execution**: `Flow` has zero hard dependencies on `window`, `document`, Shadow DOM internals, HTTP transport, or global `Registry` singletons. It runs identically in Node.js (using `@virtualstate/navigation` `Navigation`) and in browsers.
2. **Declarative Lifecycle & Chicago Protocol Flows**: Instead of hardcoding route names inside view controllers or middleware, callers emit lifecycle events (`authenticate`, `onboard`, `success`, `failure`, `cancel`, `disconnect`) or semantic Chicago Event Protocol events (`bad-request`, `unauthorized`, `forbidden`, `not-found`, `method-not-allowed`, `conflict`, `unprocessable-entity`, `bad-gateway`, `internal-server-error`, `error`), qualified by `scope` and optional payload attributes matched via `@dashkite/reactive/event-selector`.
3. **Backward Compatibility**: `Router.run({ before, after })` continues to support `@dashkite/registry` (`"application"` and `"presence"` `Topic`) and `Session.before` / `Session.after` middleware for existing applications while delegating internally to `Flow.make`.

## 2. Architecture Overview

A `Flow` instance coordinates two `@dashkite/reactive` channels driven by `@dashkite/river`'s `start`:

1. **Navigation Pipeline (`navigations` `Channel`)**:
   ```text
   Navigate.bridge -> track -> Page.find -> before -> Page.go -> after
   ```
   - `Navigate.bridge` intercepts Navigation API `navigate` events (`push`, `replace`, `traverse`) and forwards URL targets onto `navigations`.
   - `Page.find` resolves `event.target` via `router.query` and canonicalizes `url` via `router.link`.
   - `before` runs caller middleware (such as authentication or capability guards). If `before` drops a context (does not `yield` it), `Page.go` does not run and `current` remains unchanged.
   - `Page.go` updates `current` (`{ name, bindings, url, data }`) and invokes `context.data.apply(context)` if defined.
   - `after` runs post-render middleware.
   - `track` resolves the active navigation's completion promise once the item finishes or is filtered out by `Page.find` / `before`. A `runPipeline` recovery loop isolates in-flight errors in `Page.find` (`router.query`/`router.link`), `before`, or `after` by rejecting only the active navigation's deferred and restarting the listener on the open `navigations` channel without halting future navigations.

2. **Flow Event Pipeline (`events` `Channel` + `EventReactor`)**:
   - `Flow.make` pre-validates every selector key in `flows` with `Flow.isValidSelector`, failing fast on malformed selector syntax or unsupported `&` / `|` operators.
   - `emit(event)` validates `event.name` (non-empty identifier matching `/^[a-zA-Z][\w\-]*$/` without `'.'`, requiring `{ scope, name }` for scoped events), optional `event.scope` (`/^[a-zA-Z][\w\-]*$/`), and optional `event.origin` (plain object), then sends a shallow copy onto `events`.
   - `EventReactor.make(events.listen()).when("*", ...)` routes every validated event through a single transition handler so overlapping selectors never double-fire.

## 3. Selector Specificity, Deferred Origin Resolution & `$return` Preservation

### Why Specificity Lives in `resolveTransition`

In `@dashkite/reactive/event-selector`, an unqualified selector such as `"success"` parses as `{ scope: "*", name: "success" }`, which matches both `{ name: "success" }` and `{ scope: "remove", name: "success" }`. Registering separate `.when` handlers on one `EventReactor` would invoke multiple handlers for a single event and depend on object key order.

Cordoba prevents double transitions and declaration-order traps by routing events through `.when("*", ...)` and evaluating `Flow.resolveTransition` per scope:

1. Within a single `flowMap`, each selector key is split into top-level comma-separated clauses (ignoring commas inside quoted `[...]` values) and tested with `match(clause, event)`.
2. Each matching clause receives a specificity score:
   - Concrete non-negated scope (`<scope>.<name>` or `<scope>.*` where `<scope> != "*"`): `+4`
   - Concrete non-negated name (`<name> != "*"`): `+2`
   - Property predicate (`[...]`): `+1`
3. The matching entry with the highest specificity score wins within that `flowMap` (breaking ties in favor of earlier declaration order), so `"remove.success"` (`score 6`) beats `"success"` (`score 2`) even when `"success"` is declared first, and `"conflict[operation='archive']"` (`score 3`) beats `"bad-request, conflict, unprocessable-entity"` (`score 2`).
4. Route-level flow tables are searched ahead of `flows.$global`, so any route-level match always overrides `$global`.

### Deferred Optimistic Origin Resolution (`event.origin`)

Optimistic HX workflows navigate immediately from an authoring route `A` (such as `"post edit"` with `{ post: "p1" }`) to a destination route `B` (such as `"post view"`) while the persistence request continues in the background. If that background request later emits a terminal Chicago failure event carrying `origin: { route, target?, bindings? }`:

1. **Stale Navigation Guard**: If `origin.target` is a non-empty string and `current.name` differs from both `origin.target` and `origin.route`, the author has already moved on to an unrelated route; Cordoba ignores the stale failure and returns `undefined` without hijacking their active page.
2. **Origin-First Lookup**: Otherwise Cordoba searches `flows[origin.route]` first, then `flows[current.name]` (when different), and finally `flows.$global`.
3. **Origin Binding Restoration**: `origin.bindings` is merged into `bindingContext.bindings` alongside `current.bindings` and `event.bindings`, ensuring `$bindings.<param>` templates on `flows[origin.route]` (such as `$bindings.post`) restore the original route parameters cleanly.

### Multi-Step `$return` Lifecycle

Authentication, onboarding, and recoverable error flows often span multiple views (`protected route -> connect -> author add -> protected route`):

1. When either a transition or an emitted event sets `preserveDestination: true` (such as `$global["authenticate, unauthorized"]` or a route-guard `authenticate` event), Cordoba captures `event.destination`, `{ name: event.route, bindings: event.bindings }`, `{ name: event.origin.route, bindings: event.origin.bindings }`, or `current`—unless `candidate.name == transition.target` or an error transition without an explicit candidate is preserving an already-saved `$return`.
2. An intermediate transition such as `connect.onboard -> author add` does not clear the saved destination, so `$return` survives onboarding.
3. When a transition targets `"$return"`, Cordoba pops the saved destination and merges its bindings with any resolved `transition.bindings`. If no destination was saved, it uses `transition.fallback` if present, or rejects with an error.
4. Emitting `"cancel"` or `"disconnect"` always clears any saved `$return` destination (and `"disconnect"` invokes `options.onDisconnect` if provided). Emitting any error event (`!(event.name in [ "authenticate", "onboard", "success", "cancel", "disconnect" ])`, covering `"failure"` and Chicago error events such as `"bad-gateway"`, `"conflict"`, and `"not-found"`) clears `$return` when it executes a transition without `preserveDestination: true` on either the transition or the event, while preserving `$return` when `preserveDestination: true` is set or when no transition runs (allowing in-page retries).

## 4. Same-URL Refresh & History Replacement

In browser workflows such as adding or removing an embedded comment on `post view`, a transition (`comment-add.success`) targets the same route and URL (`/posts/p1`) with `replace: true`.

- Legacy `Navigate.bridge` dropped navigations whenever `url.href == currentUrl`.
- `Flow.navigate` forwards `{ history: "replace", info: { refresh: true, ... } }` to `navigation.navigate`, and `Navigate.bridge` intercepts whenever `changed || Boolean(event.info?.refresh)` is true.
- This re-runs `Page.find -> before -> Page.go -> after` without adding a duplicate browser history entry.

## 5. Browser Polyfill & Dual Build Targets

`@virtualstate/navigation@1.0.1-alpha.209` maps `"./polyfill"` `"require"` to a CommonJS file inside a `"type": "module"` package, which fails under Node.js `require()`. Cordoba therefore imports `@virtualstate/navigation/polyfill` dynamically inside `Flow.start` only when `( typeof window != "undefined" ) && ( !globalThis.navigation? )`, and compiles both `browser` (`build/browser/src/`) and `node` (`build/node/src/`) targets.
