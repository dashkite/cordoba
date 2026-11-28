import Channel from "@dashkite/reactive/channel"
import EventReactor from "@dashkite/reactive/event-reactor"
import { start } from "@dashkite/river"
import { pipe, identity } from "@dashkite/joy/function"
import { getx } from "@dashkite/joy/object"
import { isObject, isFunction, isString } from "@dashkite/joy/type"

lifecycleEvents = [
  "authenticate"
  "onboard"
  "success"
  "failure"
  "cancel"
  "disconnect"
]

lifecyclePattern = lifecycleEvents.join ", "

scopePattern = /^[a-zA-Z][\w\-]*$/

dottedEventMessage = "cordoba: event.name must not contain '.' " +
  "(use { scope, name } instead)"

bindingExpressionPattern = /^(\$(?:bindings|result|actor|data))\.(.+)$/

bindingRoots =
  "$bindings": "bindings"
  "$result": "result"
  "$actor": "actor"
  "$data": "data"

isNonEmptyString = ( value ) ->
  ( isString value ) && ( value.trim() != "" )

toUrl = ( target, base ) ->
  if target instanceof URL
    target
  else
    new URL ( String target ), ( base ? "https://localhost/" )

createDeferred = ->
  resolve = undefined
  reject = undefined
  promise = new Promise ( res, rej ) ->
    resolve = res
    reject = rej
  { promise, resolve, reject }

isValidNavigationEvent = ( event ) ->
  ( event.name == "navigate" ) && ( event.target? )

ensurePolyfill = ->
  if ( typeof window != "undefined" ) && ( !globalThis.navigation? )
    await import( "@virtualstate/navigation/polyfill" )
  return

Navigate =

  navigable: ( event ) ->
    event.canIntercept &&
      !event.hashChange &&
      !event.downloadRequest &&
      !event.formData &&
      ( event.navigationType in [ "push", "replace", "traverse" ])

  bridge: ({ navigations, navigation, signal }) ->
    if navigation?
      onNavigate = ( event ) ->
        if ( !signal?.aborted ) && ( Navigate.navigable event )
          url = new URL event.destination.url
          currentUrl = navigation.currentEntry?.url ?
            globalThis.window?.location?.href
          changed = url.href != currentUrl
          refresh = Boolean event.info?.refresh
          event.intercept handler: ->
            if changed || refresh
              { promise, resolve, reject } = do createDeferred
              navigations.send
                name: "navigate"
                target: url
                info: event.info
                done: { resolve, reject }
              await promise
      navigation.addEventListener "navigate", onNavigate
      if signal?
        signal.addEventListener "abort", ->
          navigation.removeEventListener "navigate", onNavigate
        , { once: true }

validateMakeOptions = ( options ) ->
  if !( isObject options )
    throw new TypeError "cordoba: options must be an object"
  if !( isObject options.flows )
    throw new TypeError "cordoba: flows must be an object"
  validRouter = ( isObject options.router ) &&
    ( isFunction options.router.query ) &&
    ( isFunction options.router.link )
  if !validRouter
    throw new TypeError "cordoba: router must provide query and link"
  if ( options.before? ) && ( !( isFunction options.before ))
    throw new TypeError "cordoba: before must be a function"
  if ( options.after? ) && ( !( isFunction options.after ))
    throw new TypeError "cordoba: after must be a function"
  if ( options.onDisconnect? ) && ( !( isFunction options.onDisconnect ))
    throw new TypeError "cordoba: onDisconnect must be a function"

validateLifecycleEvent = ( event ) ->
  if ( !event? ) || ( !( isNonEmptyString event.name ))
    throw new TypeError "cordoba: event.name must be a non-empty string"
  if event.name.includes "."
    throw new TypeError dottedEventMessage
  if !( event.name in lifecycleEvents )
    throw new TypeError "cordoba: unknown lifecycle event #{ event.name }"
  if event.scope?
    validScope = ( isNonEmptyString event.scope ) &&
      ( scopePattern.test event.scope )
    if !validScope
      msg = "cordoba: event.scope must be a valid identifier without '.'"
      throw new TypeError msg
  return

resolveTransition = ( flows, routeName, event ) ->
  if !( isObject flows )
    throw new TypeError "cordoba: flows must be an object"
  if ( !event? ) || ( !( isNonEmptyString event.name ))
    throw new TypeError "cordoba: event.name must be a non-empty string"
  if event.name.includes "."
    throw new TypeError dottedEventMessage

  hasScope = isNonEmptyString event.scope
  scopedKey = if hasScope then "#{ event.scope }.#{ event.name }"
  routeFlows = if routeName? then flows[ routeName ]
  globalFlows = flows.$global

  if hasScope && ( routeFlows?[ scopedKey ]? )
    routeFlows[ scopedKey ]
  else if routeFlows?[ event.name ]?
    routeFlows[ event.name ]
  else if hasScope && ( globalFlows?[ scopedKey ]? )
    globalFlows[ scopedKey ]
  else
    globalFlows?[ event.name ]

resolveBindings = ( templateBindings, context = {}) ->
  if templateBindings?
    if !( isObject templateBindings )
      throw new TypeError "cordoba: transition bindings must be an object"
    resolved = {}
    for key, expression of templateBindings
      if ( !( isString expression )) || ( !( expression.startsWith "$" ))
        resolved[ key ] = expression
      else if expression == "$identity"
        resolved[ key ] = context.identity
      else if ( matched = bindingExpressionPattern.exec expression )?
        source = context[ bindingRoots[ matched[ 1 ]]]
        resolved[ key ] = getx matched[ 2 ], source
      else
        throw new Error "cordoba: unknown binding expression #{ expression }"
    resolved
  else
    {}

selectCandidate = ( event, current ) ->
  if event.destination?
    event.destination
  else if event.route?
    name: event.route
    bindings: event.bindings ? {}
  else if current?
    name: current.name
    bindings: current.bindings ? {}

makeFlow = ( options ) ->
  validateMakeOptions options

  { flows, router } = options
  navigationTarget = options.navigation ? globalThis.navigation
  before = options.before ? identity
  after = options.after ? identity

  events = Channel.make()
  navigations = Channel.make()
  abortController = new AbortController
  pending = new WeakMap

  current = undefined
  returnTarget = undefined
  activeDone = undefined
  started = false
  disposed = false
  navigateTail = Promise.resolve()

  serializeNavigation = ( task ) ->
    next = navigateTail.then task
    navigateTail = Promise.allSettled [ next ]
    next

  waitForActiveTransition = ->
    settled = new WeakSet
    microtasks = 0
    while ( microtasks < 20 ) && ( navigationTarget?.transition? )
      activeTransition = navigationTarget.transition
      if settled.has activeTransition
        microtasks += 1
        await Promise.resolve()
      else
        microtasks = 0
        settled.add activeTransition
        await Promise.allSettled [ activeTransition.finished ]
    return

  baseUrl = ->
    navigationTarget?.currentEntry?.url ?
      globalThis.window?.location?.href ?
      "https://localhost/"

  sendNavigation = ( target, info ) ->
    { promise, resolve, reject } = do createDeferred
    navigations.send
      name: "navigate"
      target: target
      info: info
      done: { resolve, reject }
    await promise

  track = ( source ) ->
    for await item from source
      activeDone = item.done
      yield item
      activeDone?.resolve undefined
      activeDone = undefined
    return

  Page =

    find: ( source ) ->
      for await event from source when isValidNavigationEvent event
        if ( page = await router.query event.target )?
          { data: { name }, bindings } = page
          linked = await router.link { name, bindings }
          url = toUrl linked, ( do baseUrl )
          yield { page..., url }
      return

    go: ( source ) ->
      for await context from source
        current =
          name: context.data?.name
          bindings: context.bindings ? {}
          url: context.url
          data: context.data
        try
          applied = if isFunction context.data?.apply
            await context.data.apply context
          yield applied ? context
        catch error
          activeDone?.reject error
          activeDone = undefined
      return

  navigate = ( target, navigateOptions = {}) ->
    if disposed
      throw new Error "cordoba: flow navigator has been disposed"
    if ( !( isObject target )) || ( !( isNonEmptyString target.name ))
      throw new TypeError "cordoba: target.name must be a non-empty string"

    { replace = false, refresh = false } = navigateOptions
    bindings = target.bindings ? {}
    linked = router.link { name: target.name, bindings }
    if !linked?
      throw new Error "cordoba: unable to link route #{ target.name }"

    performNavigation = ->
      if disposed
        throw new Error "cordoba: flow navigator has been disposed"
      url = toUrl linked, ( do baseUrl )
      if navigationTarget?
        await do waitForActiveTransition
        { finished } = navigationTarget.navigate url.toString(),
          history: if replace then "replace" else "push"
          info: { refresh, name: target.name, bindings }
        await finished
      else
        await sendNavigation url, { refresh, name: target.name, bindings }

    serializeNavigation performNavigation

  resolveTarget = ( transition, event, resolvedBindings ) ->
    if transition.target == "$return"
      saved = returnTarget
      returnTarget = undefined
      if saved?
        name: saved.name
        bindings: Object.assign {}, saved.bindings, resolvedBindings
      else if transition.fallback?
        name: transition.fallback
        bindings: resolvedBindings
      else
        msg = "cordoba: $return has no saved destination and no fallback"
        throw new Error msg
    else
      if event.name == "cancel"
        returnTarget = undefined
      else if ( event.name == "failure" ) &&
          ( !( transition.preserveDestination || event.preserveDestination ))
        returnTarget = undefined
      name: transition.target
      bindings: resolvedBindings

  handleEvent = ( event ) ->
    transition = resolveTransition flows, current?.name, event
    if event.name == "disconnect"
      returnTarget = undefined
      if options.onDisconnect?
        await options.onDisconnect event

    if transition?
      if transition.preserveDestination || event.preserveDestination
        candidate = selectCandidate event, current
        if ( candidate? ) && ( candidate.name != transition.target )
          returnTarget =
            name: candidate.name
            bindings: candidate.bindings ? {}

      resolvedIdentity = if isFunction options.identity
        do options.identity
      else
        options.identity

      bindingContext =
        bindings: Object.assign {}, current?.bindings, event.bindings
        result: event.result ? {}
        actor: event.actor ? {}
        data: event.data ? current?.data ? {}
        identity: event.identity ? resolvedIdentity

      resolvedBindings = resolveBindings transition.bindings, bindingContext
      target = resolveTarget transition, event, resolvedBindings

      await navigate target,
        replace: Boolean transition.replace
        refresh: true
    else
      if event.name == "cancel"
        returnTarget = undefined
      undefined

  eventReactor = EventReactor
    .make events.listen()
    .when lifecyclePattern, ( payload ) ->
      itemDeferred = pending.get payload
      pending.delete payload
      try
        result = await handleEvent payload
        itemDeferred?.resolve result
      catch error
        itemDeferred?.reject error

  pipeline = pipe [
    track
    Page.find
    before
    Page.go
    after
  ]

  runPipeline = ->
    running = true
    while running && ( !disposed ) && ( !navigations.closed )
      try
        await start pipeline navigations.listen()
        running = false
      catch error
        if activeDone?
          activeDone.reject error
          activeDone = undefined
        else
          running = false
    return

  syncInitialTarget = ( initialTarget ) ->
    if initialTarget != false
      isNamed = ( isObject initialTarget ) &&
        ( isNonEmptyString initialTarget.name )
      if isNamed
        await navigate initialTarget, replace: true
      else
        target = initialTarget ?
          navigationTarget?.currentEntry?.url ?
          globalThis.window?.location
        if target?
          targetUrl = toUrl target, ( do baseUrl )
          currentUrl = navigationTarget?.currentEntry?.url
          if ( navigationTarget? ) && ( targetUrl.href != currentUrl )
            await serializeNavigation ->
              if disposed
                throw new Error "cordoba: flow navigator has been disposed"
              await do waitForActiveTransition
              { finished } = navigationTarget.navigate targetUrl.toString(),
                history: "replace"
                info: { refresh: true }
              await finished
          else
            await sendNavigation targetUrl
    return

  startFlow = ( initialTarget ) ->
    if disposed
      throw new Error "cordoba: flow navigator has been disposed"
    if !started
      started = true
      await do ensurePolyfill
      navigationTarget ?= globalThis.navigation

      start eventReactor
      do runPipeline
      Navigate.bridge
        navigations: navigations
        navigation: navigationTarget
        signal: abortController.signal

      await syncInitialTarget initialTarget

  emit = ( event ) ->
    if disposed
      throw new Error "cordoba: flow navigator has been disposed"
    validateLifecycleEvent event

    payload = { event... }
    new Promise ( resolve, reject ) ->
      pending.set payload, { resolve, reject }
      events.send payload

  dispose = ->
    if !disposed
      disposed = true
      abortController.abort()
      if !events.closed
        events.close()
      if !navigations.closed
        navigations.close()
    return

  handle =
    start: startFlow
    emit: emit
    navigate: navigate
    dispose: dispose

  Object.defineProperty handle, "current",
    enumerable: true
    get: -> current

  handle

Flow =
  resolveTransition: resolveTransition
  resolveBindings: resolveBindings
  make: makeFlow

export { Flow, Navigate }
export default Flow
