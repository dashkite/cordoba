# Testing

This document describes the testing and linting workflow for `@dashkite/cordoba`.

## Test Suite Architecture

Tests are written declaratively using `@dashkite/amen`, `@dashkite/amen-console`, and `@dashkite/assert` in `test/` with **zero mocks**:

- `test/helpers.coffee`: Real URL/path-template route table (`{ query, link }`), Central Park `flows` fixture, and real `@virtualstate/navigation` `Navigation` factory.
- `test/flow.coffee`: Tests `Flow.resolveTransition` precedence (`<scope>.<name>` -> `<name>` -> `$global.<scope>.<name>` -> `$global.<name>`), `Flow.resolveBindings` (`$bindings.*`, `$result.*`, `$actor.*`, `$data.*`, `$identity`, literals, unknown root rejection), `$return` preservation across `connect` and `onboard` (via both transition-level and event-level `preserveDestination: true` with `event.destination` or `event.route`), `fallback`, `$global.failure` `$return` clearing vs. in-page retry/`preserveDestination: true` preservation, same-URL `refresh` with `replace: true`, `cancel`/`disconnect` cleanup, `dispose()`, strict `emit`/`resolveTransition` lifecycle validation, FIFO concurrent `navigate()` and rapid `emit()` serialization (including failed-navigation non-poisoning), pipeline error recovery across `before`/`after`/`router.query`/`router.link`, `start(url)` `currentEntry` sync, `traverse` (`back`/`forward`) interception, and public boundary preconditions.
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
