# Cordoba

*A reactive, DOM-free Navigation API router and declarative Flow Navigator.*

[![Hippocratic License HL3-CORE](https://img.shields.io/static/v1?label=Hippocratic%20License&message=HL3-CORE&labelColor=5e2751&color=bc8c3d)](https://firstdonoharm.dev/version/3/0/core.html)

Cordoba is a reactive client-side router and declarative Flow Navigator built on the Navigation API. It coordinates navigation middleware pipelines, application lifecycle transitions (`authenticate`, `onboard`, `success`, `failure`, `cancel`, `disconnect`), and Chicago Event Protocol semantic events (`bad-request`, `unauthorized`, `conflict`, `unprocessable-entity`, `bad-gateway`, etc.) with zero hard dependencies on `window` or `document`.

## Features

- Built on the Navigation API (`@virtualstate/navigation`) for both browser and Node.js
- DOM-free `Flow` navigator with `@dashkite/reactive/event-selector` matching, specificity scoring, `Flow.isValidSelector`, and deferred optimistic `event.origin` rollback
- Multi-step `$return` destination preservation across `authenticate`, `onboard`, and recoverable error transitions
- Expression-driven route bindings (`$bindings.*`, `$result.*`, `$actor.*`, `$data.*`, `$identity`)
- Same-URL `refresh` and `replace` history transitions
- Composable async-generator middleware (`before`, `after`) via `@dashkite/river`
- Backward-compatible `Router.run` with `@dashkite/registry` and `"presence"` `Topic`

## Installation

```bash
pnpm install @dashkite/cordoba
```

## Usage

### Declarative Flow Navigator

```coffeescript
import { Flow } from "@dashkite/cordoba"

flow = Flow.make
  flows: flows
  router: routeTable
  navigation: navigation
  before: authGuard

await flow.start "/posts"
await flow.emit { scope: "remove", name: "success" }
do flow.dispose
```

### Registry-Backed `Router.run`

```coffeescript
import Router from "@dashkite/cordoba"

before = ( source ) ->
  for await context from source
    if isAuthorized context
      yield context
    else
      handle.navigate { name: "connect" }
  return

handle = await Router.run { before }
```

## Documentation

- [Design](docs/design.md)
- [Interfaces](docs/interfaces.md)
- [Reference](docs/reference.md)
- [Recipes](docs/recipes.md)
- [Testing](docs/testing.md)
- [Technical Notes](docs/technical-notes.md)
