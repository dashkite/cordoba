# Technical Notes

### Navigation API Integration & Same-URL Refresh

Cordoba delegates low-level history and transition details to the [Navigation API](https://developer.mozilla.org/en-US/docs/Web/API/Navigation_API) via `@virtualstate/navigation`.

`Navigate.bridge` attaches a `"navigate"` listener on the configured `navigation` instance and intercepts navigable `"push"`, `"replace"`, and `"traverse"` transitions whenever the destination URL differs from `currentEntry.url` **or** `event.info?.refresh` is truthy. That allows scoped in-place transitions (such as `comment-add.success` on `post view`) to re-run the route pipeline without adding duplicate history entries (`history: "replace"`).

### Listener Cleanup (`AbortController`)

`@virtualstate/navigation`'s `EventTargetListeners` implementation does not honor `{ signal }` passed in `addEventListener` options. `Navigate.bridge` therefore registers an explicit `abort` listener on `AbortController.signal` that invokes `navigation.removeEventListener("navigate", onNavigate)` and guards `onNavigate` with `!signal?.aborted`, ensuring `dispose()` stops interception cleanly.

### Node.js / Browser Polyfill Compatibility

`@virtualstate/navigation@1.0.1-alpha.209` maps `"./polyfill"` `"require"` to a CommonJS bundle inside a `"type": "module"` package, which fails under Node.js CommonJS `require()`. Cordoba loads `@virtualstate/navigation/polyfill` dynamically via `await import(...)` inside `Flow.start` only when `typeof window != "undefined"` and `globalThis.navigation` is absent, keeping `build/node/` completely DOM-free while preserving automatic browser polyfilling.

### Reactive Selector Validation & Specificity Scoring

`@dashkite/reactive/event-selector` parses binary `&` and `|` expressions in its grammar (`binaryExpression`) without handling `{ operator, first, second }` AST nodes in `Evaluators.selector`, and requires trimmed clause boundaries before leading `*` wildcards. `Flow.isValidSelector` and `Flow.resolveTransition` split selector keys into top-level comma-separated clauses (respecting single- and double-quoted `[prop='val']` literals), reject `&` / `|` outside quotes, unbalanced brackets/quotes, and empty comma segments, and evaluate each trimmed clause via `@dashkite/reactive/event-selector`'s memoized `match(clause, event)`. Matching clauses are scored by specificity (`+4` concrete non-negated scope, `+2` concrete non-negated name, `+1` property predicate `[...]`) so declaration order within a route's flow table never shadows more specific scoped or property-filtered rules.

### Pipeline, Flow Reactor & Deferred Origin Coordination

Cordoba runs two independent `@dashkite/reactive` channels driven by `@dashkite/river`'s `start`:
- `navigations`: `track -> Page.find -> before -> Page.go -> after` inside a `runPipeline` recovery loop that rejects only the active navigation's deferred on in-flight errors (`Page.find`, `before`, `after`) and keeps the pipeline alive for subsequent navigations (while exiting cleanly on startup errors or `dispose()`).
- `events`: `EventReactor` matching `"*"` across all validated lifecycle and Chicago Event Protocol events (`/[a-zA-Z][\w\-]*/`) and dispatching at most one transition via `Flow.resolveTransition` (checking `flows[event.origin.route]` ahead of `flows[current.name]` and `flows.$global` for deferred optimistic rollback while skipping stale `event.origin` events once the person has navigated away from `origin.target` and `origin.route`).

`Flow.navigate` (and `startFlow`'s `"replace"` URL sync) serializes calls FIFO through a `Promise.allSettled`-backed tail queue (`navigateTail`) and awaits any active external `navigationTarget.transition` via a bounded `waitForActiveTransition` loop before invoking `navigationTarget.navigate(...)`, preventing `AbortError` collisions and ensuring failed navigations do not poison subsequent queued calls.

### Presence and Connection State

`Router.run` registers a `"presence"` `Topic` in `@dashkite/registry` and subscribes to `"connect"`, `"disconnect"`, and `"rejected"` events to update `session` (`{ connected, connecting }`) for `Session.before` and `Session.after`, unsubscribing cleanly on `dispose()`.
