# Testing

This document describes the testing and linting workflow for `@dashkite/cordoba`.

## Test Suite Architecture

Tests are written declaratively using `@dashkite/amen`, `@dashkite/amen-console`, and `@dashkite/assert` in `test/` with **zero mocks**:

- `test/helpers.coffee`: Real URL/path-template route table (`{ query, link }`), Central Park `flows` fixture, and real `@virtualstate/navigation` `Navigation` factory.
- `test/flow.coffee`: Tests `Flow.isValidSelector`, `Flow.resolveTransition` Reactive selector matching and specificity precedence (`+4` concrete scope, `+2` concrete name, `+1` property predicate `[...]`), `event.origin` deferred optimistic route precedence and stale-navigation non-hijacking, `Flow.resolveBindings` (`$bindings.*`, `$result.*`, `$actor.*`, `$data.*`, `$identity`, literals, unknown root rejection), `$return` preservation across `connect` and `onboard` (via both transition-level and event-level `preserveDestination: true` with `event.destination` or `event.route`), `fallback`, `$global` error `$return` clearing vs. in-page retry/`preserveDestination: true` preservation across `"failure"` and Chicago semantic error events (`"bad-gateway"`, `"conflict"`, `"unprocessable-entity"`), same-URL `refresh` with `replace: true`, `cancel`/`disconnect` cleanup, `dispose()`, strict `emit`/`resolveTransition` identifier validation, FIFO concurrent `navigate()` and rapid `emit()` serialization (including failed-navigation non-poisoning), pipeline error recovery across `before`/`after`/`router.query`/`router.link`, `start(url)` `currentEntry` sync, `traverse` (`back`/`forward`) interception, and public boundary preconditions.
- `test/router.coffee`: Tests `Router.run` backward compatibility (`Registry("application")`, `presence` `Topic`, `Session.before`/`Session.after`) and Flow integration.
- `test/index.coffee`: Top-level Amen runner executed in Node.js (`build/node/test/index.js`).

## Executing Tests and Linting

Run the test suite (this compiles both `browser` and `node` targets automatically — do not run `pnpm build` beforehand):

```bash
pnpm test
```

Run deterministic CoffeeScript linting:

```bash
npx genie lint
```
