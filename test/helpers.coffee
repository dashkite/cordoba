import { Navigation } from "@virtualstate/navigation"

centralParkFlows =
  $global:
    authenticate:
      target: "connect"
      preserveDestination: true
    disconnect:
      target: "posts view"
      replace: true
    failure:
      target: "posts view"
  connect:
    success:
      target: "$return"
      fallback: "posts view"
      replace: true
    onboard:
      target: "author add"
      replace: true
    cancel:
      target: "posts view"
  "author add":
    success:
      target: "$return"
      fallback: "posts view"
      replace: true
    cancel:
      target: "posts view"
  "post view":
    "remove.success":
      target: "posts view"
      replace: true
    "comment-add.success":
      target: "post view"
      bindings:
        post: "$bindings.post"
      replace: true
    "comment-remove.success":
      target: "post view"
      bindings:
        post: "$bindings.post"
      replace: true
  "post add":
    success:
      target: "post view"
      bindings:
        post: "$result.address"
    cancel:
      target: "posts view"
  "post edit":
    success:
      target: "post view"
      bindings:
        post: "$bindings.post"
    "remove.success":
      target: "posts view"
      replace: true
    cancel:
      target: "post view"
      bindings:
        post: "$bindings.post"
  "post remove":
    success:
      target: "posts view"
      replace: true
    cancel:
      target: "post view"
      bindings:
        post: "$bindings.post"

routeDefinitions = [
  {
    name: "posts view"
    patterns: [ /^\/posts$/, /^\/$/ ]
    build: -> "/posts"
  }
  {
    name: "post add"
    patterns: [ /^\/posts\/add$/ ]
    build: -> "/posts/add"
  }
  {
    name: "post edit"
    patterns: [ /^\/posts\/([^/]+)\/edit$/ ]
    params: [ "post" ]
    build: ({ post }) -> "/posts/#{ encodeURIComponent post }/edit"
  }
  {
    name: "post remove"
    patterns: [ /^\/posts\/([^/]+)\/remove$/ ]
    params: [ "post" ]
    build: ({ post }) -> "/posts/#{ encodeURIComponent post }/remove"
  }
  {
    name: "post view"
    patterns: [ /^\/posts\/([^/]+)$/ ]
    params: [ "post" ]
    build: ({ post }) -> "/posts/#{ encodeURIComponent post }"
  }
  {
    name: "author add"
    patterns: [ /^\/authors\/add$/ ]
    build: -> "/authors/add"
  }
  {
    name: "author view"
    patterns: [ /^\/authors\/([^/]+)$/ ]
    params: [ "author" ]
    build: ({ author }) -> "/authors/#{ encodeURIComponent author }"
  }
  {
    name: "connect"
    patterns: [ /^\/connect$/ ]
    build: -> "/connect"
  }
]

extractBindings = ( route, matched ) ->
  bindings = {}
  if route.params?
    for param, index in route.params
      bindings[ param ] = decodeURIComponent matched[ index + 1 ]
  bindings

matchRoute = ( pathname ) ->
  for route in routeDefinitions
    for pattern in route.patterns
      if ( matched = pattern.exec pathname )?
        found =
          route: route
          bindings: extractBindings route, matched
        break
    if found?
      break
  found

createRouteTable = ( onApply, options = {}) ->
  protectedRoutes = new Set ( options.protectedRoutes ? [])

  query: ( target ) ->
    url = if target instanceof URL
      target
    else
      new URL ( String target ), "https://central-park.test/"
    if ( found = matchRoute url.pathname )?
      { route, bindings } = found
      data:
        name: route.name
        public: !( protectedRoutes.has route.name )
        apply: ( context ) ->
          if onApply?
            await onApply context
          else
            context
      bindings: bindings
    else
      undefined

  link: ({ name, bindings = {}}) ->
    route = routeDefinitions.find ( item ) -> item.name == name
    if route?
      new URL ( route.build bindings ), "https://central-park.test"
    else
      undefined

createNavigation = ( initialPath = "/posts" ) ->
  url = "https://central-park.test#{ initialPath }"
  new Navigation
    baseURL: url
    entries: [{ url: url }]

waitMicrotasks = ->
  await new Promise ( resolve ) -> setTimeout resolve, 10

export {
  centralParkFlows
  createRouteTable
  createNavigation
  waitMicrotasks
}
