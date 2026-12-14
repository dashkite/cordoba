import Channel from "@dashkite/reactive/channel"
import EventReactor from "@dashkite/reactive/event-reactor"
import match from "@dashkite/reactive/event-selector"
import { start } from "@dashkite/river"
import { pipe, identity } from "@dashkite/joy/function"
import { getx } from "@dashkite/joy/object"
import { isObject, isFunction, isString } from "@dashkite/joy/type"

nonErrorEvents = [
  "authenticate"
  "onboard"
  "success"
  "cancel"
  "disconnect"
]

identifierPattern = /^[a-zA-Z][\w\-]*$/

horizontalSpacePattern = /^[ \t]+|[ \t]+$/g

newlinePattern = /[\r\n]/

probeEvent =
  scope: "probe"
  name: "probe"

Score =
  scope: 4
  name: 2
  property: 1
  none: 0

dottedEventMessage = "cordoba: event.name must not contain '.' " +
  "(use { scope, name } instead)"

invalidEventNameMessage =
  "cordoba: event.name must be a valid identifier without '.'"

invalidEventScopeMessage =
  "cordoba: event.scope must be a valid identifier without '.'"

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

Selector =

  trim: ( text ) ->
    text.replace horizontalSpacePattern, ""

  step: ( state, character ) ->
    if state.quote?
      state.buffer += character
      if character == state.quote
        state.quote = undefined
    else if ( character == "'" ) || ( character == "\"" )
      state.quote = character
      state.buffer += character
    else if ( character == "&" ) || ( character == "|" )
      state.valid = false
    else if character == "["
      if state.depth > 0
        state.valid = false
      else
        state.depth += 1
        state.buffer += character
    else if character == "]"
      if state.depth == 0
        state.valid = false
      else
        state.depth -= 1
        state.buffer += character
    else if ( character == "," ) && ( state.depth == 0 )
      state.clauses.push state.buffer
      state.buffer = ""
    else
      state.buffer += character

  split: ( pattern ) ->
    if ( !( isNonEmptyString pattern )) || ( newlinePattern.test pattern )
      undefined
    else
      state =
        clauses: []
        buffer: ""
        quote: undefined
        depth: 0
        valid: true

      for character in pattern
        Selector.step state, character
        if !state.valid
          break

      if state.valid && ( !state.quote? ) && ( state.depth == 0 )
        state.clauses.push state.buffer
        trimmed = ( Selector.trim item for item in state.clauses )
        if trimmed.every ( item ) -> item != ""
          trimmed
        else
          undefined
      else
        undefined

  isValidClause: ( clause ) ->
    try
      Boolean ( match clause, probeEvent ) || true
    catch
      false

  isValid: ( pattern ) ->
    clauses = Selector.split pattern
    ( clauses? ) && ( clauses.every Selector.isValidClause )

  scoreClause: ( clause ) ->
    negated = clause.startsWith "!"
    body = if negated
      Selector.trim ( clause.slice 1 )
    else
      clause
    bracket = body.indexOf "["
    hasProperty = bracket >= 0
    head = if hasProperty
      Selector.trim ( body.slice 0, bracket )
    else
      body
    dot = head.indexOf "."
    hasDot = dot >= 0
    scope = if hasDot
      Selector.trim ( head.slice 0, dot )
    else
      "*"
    name = if hasDot
      Selector.trim ( head.slice ( dot + 1 ))
    else
      head

    scopeScore = if ( !negated ) && ( scope != "*" )
      Score.scope
    else
      Score.none
    nameScore = if ( !negated ) && ( name != "*" )
      Score.name
    else
      Score.none
    propertyScore = if hasProperty then Score.property else Score.none
    scopeScore + nameScore + propertyScore

  evaluateClause: ( clause, event, pattern ) ->
    try
      Boolean ( match clause, event )
    catch
      throw new TypeError "cordoba: invalid event selector #{ pattern }"

  matchPattern: ( pattern, event ) ->
    clauses = Selector.split pattern
    if !clauses?
      throw new TypeError "cordoba: invalid event selector #{ pattern }"
    else
      matchedScore = undefined
      for clause in clauses
        if Selector.evaluateClause clause, event, pattern
          score = Selector.scoreClause clause
          if ( !matchedScore? ) || ( score > matchedScore )
            matchedScore = score
      matchedScore

  selectFromMap: ( flowMap, event ) ->
    if isObject flowMap
      selected = undefined
      bestScore = -1
      for pattern, transition of flowMap
        score = Selector.matchPattern pattern, event
        if ( score? ) && ( score > bestScore )
          bestScore = score
          selected = transition
      selected
    else
      undefined

Origin =

  isStale: ( event, routeName ) ->
    originRoute = event.origin?.route
    originTarget = event.origin?.target
    ( isNonEmptyString originRoute ) &&
      ( isNonEmptyString originTarget ) &&
      ( isNonEmptyString routeName ) &&
      ( routeName != originTarget ) &&
      ( routeName != originRoute )

  resolveScopes: ( routeName, event ) ->
    scopes = []
    originRoute = event.origin?.route
    if isNonEmptyString originRoute
      scopes.push { key: originRoute, source: "origin" }
    if ( isNonEmptyString routeName ) && ( routeName != originRoute )
      scopes.push { key: routeName, source: "current" }
    scopes.push { key: "$global", source: "global" }
    scopes

validateFlowSelectors = ( flows ) ->
  for _, flowMap of flows when isObject flowMap
    for pattern of flowMap
      if !( Selector.isValid pattern )
        throw new TypeError "cordoba: invalid event selector #{ pattern }"
  return

validateMakeOptions = ( options ) ->
  if !( isObject options )
    throw new TypeError "cordoba: options must be an object"
  if !( isObject options.flows )
    throw new TypeError "cordoba: flows must be an object"
  validateFlowSelectors options.flows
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

validateEvent = ( event ) ->
  if ( !event? ) || ( !( isNonEmptyString event.name ))
    throw new TypeError "cordoba: event.name must be a non-empty string"
  if event.name.includes "."
    throw new TypeError dottedEventMessage
  if !( identifierPattern.test event.name )
    throw new TypeError invalidEventNameMessage
  if event.scope?
    validScope = ( isNonEmptyString event.scope ) &&
      ( identifierPattern.test event.scope )
    if !validScope
      throw new TypeError invalidEventScopeMessage
  if ( event.origin? ) && ( !( isObject event.origin ))
    throw new TypeError "cordoba: event.origin must be an object"
  return

resolveMatch = ( flows, routeName, event ) ->
  if !( isObject flows )
    throw new TypeError "cordoba: flows must be an object"
  validateEvent event

  if Origin.isStale event, routeName
    undefined
  else
    matched = undefined
    for entry in Origin.resolveScopes routeName, event
      candidate = Selector.selectFromMap flows[ entry.key ], event
      if candidate?
        matched =
          transition: candidate
          source: entry.source
        break
    matched

resolveTransition = ( flows, routeName, event ) ->
  ( resolveMatch flows, routeName, event )?.transition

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
  else if isNonEmptyString event.origin?.route
    name: event.origin.route
    bindings: Object.assign {}, event.origin.bindings, event.bindings
  else if current?
    name: current.name
    bindings: current.bindings ? {}

isErrorEvent = ( event ) ->
  !( event.name in nonErrorEvents )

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
        message = "cordoba: $return has no saved destination and no fallback"
        throw new Error message
    else
      preserve = Boolean (
        transition.preserveDestination || event.preserveDestination
      )
      if event.name == "cancel"
        returnTarget = undefined
      else if ( isErrorEvent event ) && ( !preserve )
        returnTarget = undefined
      name: transition.target
      bindings: resolvedBindings

  mergeBindings = ( event, source ) ->
    if source == "current"
      Object.assign {}, event.origin?.bindings, current?.bindings,
        event.bindings
    else
      Object.assign {}, current?.bindings, event.origin?.bindings,
        event.bindings

  shouldCaptureReturn = ( event ) ->
    hasExplicit = ( event.destination? ) ||
      ( event.route? ) ||
      ( isNonEmptyString event.origin?.route )
    ( !( isErrorEvent event )) || ( !returnTarget? ) || hasExplicit

  captureReturnTarget = ( transition, event ) ->
    preserve = Boolean (
      transition.preserveDestination || event.preserveDestination
    )
    if preserve && ( shouldCaptureReturn event )
      candidate = selectCandidate event, current
      if ( candidate? ) && ( candidate.name != transition.target )
        returnTarget =
          name: candidate.name
          bindings: candidate.bindings ? {}
    return

  buildBindingContext = ( event, source ) ->
    resolvedIdentity = if isFunction options.identity
      do options.identity
    else
      options.identity

    bindings: mergeBindings event, source
    result: event.result ? {}
    actor: event.actor ? {}
    data: event.data ? current?.data ? {}
    identity: event.identity ? resolvedIdentity

  executeTransition = ( matched, event ) ->
    { transition, source } = matched
    captureReturnTarget transition, event
    bindingContext = buildBindingContext event, source
    resolvedBindings = resolveBindings transition.bindings, bindingContext
    target = resolveTarget transition, event, resolvedBindings

    await navigate target,
      replace: Boolean transition.replace
      refresh: true

  handleEvent = ( event ) ->
    if event.name == "disconnect"
      returnTarget = undefined
      if options.onDisconnect?
        await options.onDisconnect event

    if Origin.isStale event, current?.name
      undefined
    else
      matched = resolveMatch flows, current?.name, event
      if matched?
        await executeTransition matched, event
      else
        if event.name == "cancel"
          returnTarget = undefined
        undefined

  eventReactor = EventReactor
    .make events.listen()
    .when "*", ( payload ) ->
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
    validateEvent event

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
  isValidSelector: Selector.isValid
  resolveTransition: resolveTransition
  resolveBindings: resolveBindings
  make: makeFlow

export { Flow, Navigate }
export default Flow
