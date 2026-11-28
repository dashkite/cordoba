# Cordoba Design

This document describes the architecture of `@dashkite/cordoba`, a DOM-free reactive Navigation API router and declarative Flow Navigator. For formal function signatures and boundary contracts, read [Interfaces](interfaces.md).

---

## 1. Design Objectives

Cordoba separates **URL resolution** (owned by an injected route adapter such as `@dashkite/monterey`) from **application flow transitions** (owned by Cordoba's `Flow` navigator).

1. **DOM-Free & HTTP-Free Execution**: `Flow` has zero hard dependencies on `window`, `document`, Shadow DOM internals, HTTP transport, or global `Registry` singletons. It runs identically in Node.js (using `@virtualstate/navigation` `Navigation`) and in browsers.
2. **Declarative Lifecycle Flows**: Instead of hardcoding route names inside view controllers or middleware, callers emit generic lifecycle events (`authenticate`, `onboard`, `success`, `failure`, `cancel`, `disconnect`), optionally qualified by a `scope` (`remove.success`, `comment-add.success`).
3. **Backward Compatibility**: `Router.run({ before, after })` continues to support `@dashkite/registry` (`"application"` and `"presence"` `Topic`) and `Session.before` / `Session.after` middleware for existing applications while delegating internally to `Flow.make`.

---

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
   - `emit(event)` strictly validates `event.name` (must be one of the six `lifecycleEvents` without `'.'`, requiring `{ scope, name }` for scoped events) and optional `event.scope` (`/^[a-zA-Z][\w\-]*$/`), failing fast with `TypeError` instead of silently ignoring malformed events, then sends a shallow copy onto `events`.
   - `EventReactor.make(events.listen())` matches lifecycle events (`"authenticate, onboard, success, failure, cancel, disconnect"`) via `@dashkite/reactive/event-selector`.
   - A single transition handler calls `Flow.resolveTransition(flows, current?.name, event)` so scoped and unqualified rules never double-fire.

---

## 3. Precedence & `$return` Preservation

### Why Precedence Lives in `resolveTransition`

In `@dashkite/reactive/event-selector`, an unqualified selector such as `"success"` parses as `{ scope: "*", name: "success" }`, which matches both `{ name: "success" }` and `{ scope: "remove", name: "success" }`. Registering separate `.when` handlers for `"remove.success"` and `"success"` on one `EventReactor` would invoke both handlers for a single scoped event.

Cordoba avoids double transitions by routing all six lifecycle events through one `EventReactor` match and evaluating `Flow.resolveTransition` in strict four-step precedence:

1. `flows[routeName]["<scope>.<name>"]` (when `event.scope` is non-empty)
2. `flows[routeName]["<name>"]`
3. `flows.$global["<scope>.<name>"]` (when `event.scope` is non-empty)
4. `flows.$global["<name>"]`

### Multi-Step `$return` Lifecycle

Authentication and onboarding often span multiple views (`protected route -> connect -> author add -> protected route`):

1. When either a transition or an emitted event sets `preserveDestination: true` (typically `$global.authenticate` or a route-guard `authenticate` event), Cordoba captures `event.destination`, `{ name: event.route, bindings: event.bindings }`, or `current`—unless `candidate.name == transition.target` (preventing self-clobbering if authentication is re-triggered while already on `connect`).
2. An intermediate transition such as `connect.onboard -> author add` does not clear the saved destination, so `$return` survives onboarding.
3. When a transition targets `"$return"`, Cordoba pops the saved destination and merges its bindings with any resolved `transition.bindings`. If no destination was saved, it uses `transition.fallback` if present, or rejects with an error.
4. Emitting `"cancel"` or `"disconnect"` clears any saved `$return` destination (and `"disconnect"` invokes `options.onDisconnect` if provided). Emitting `"failure"` also clears any saved `$return` destination when it executes a `failure` transition (such as `$global.failure` to `posts view`) without `preserveDestination: true` on either the transition or the event, while preserving `$return` when no `failure` transition runs (allowing in-page retries).

---

## 4. Same-URL Refresh & History Replacement

In browser workflows such as adding or removing an embedded comment on `post view`, a transition (`comment-add.success`) targets the same route and URL (`/posts/p1`) with `replace: true`.

- Legacy `Navigate.bridge` dropped navigations whenever `url.href == currentUrl`.
- `Flow.navigate` forwards `{ history: "replace", info: { refresh: true, ... } }` to `navigation.navigate`, and `Navigate.bridge` intercepts whenever `changed || Boolean(event.info?.refresh)` is true.
- This re-runs `Page.find -> before -> Page.go -> after` without adding a duplicate browser history entry.

---

## 5. Browser Polyfill & Dual Build Targets

`@virtualstate/navigation@1.0.1-alpha.209` maps `"./polyfill"` `"require"` to a CommonJS file inside a `"type": "module"` package, which fails under Node.js `require()`. Cordoba therefore imports `@virtualstate/navigation/polyfill` dynamically inside `Flow.start` only when `( typeof window != "undefined" ) && ( !globalThis.navigation? )`, and compiles both `browser` (`build/browser/src/`) and `node` (`build/node/src/`) targets.
