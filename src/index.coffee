import Registry from "@dashkite/registry"
import Topic from "@dashkite/reactive/topic"
import { pipe, identity } from "@dashkite/joy/function"
import { isObject } from "@dashkite/joy/type"
import Flow from "./flow"

Router =

  defaults:
    before: identity
    after: identity

  run: ( application = {}) ->
    if !( isObject application )
      throw new TypeError "cordoba: application must be an object"

    config = { @defaults..., application... }
    router = config.router ? await Registry.get "application"
    navigationTarget = config.navigation ? globalThis.navigation

    presence = Registry.set "presence", Topic.make()
    presenceSubscription = presence.subscribe()

    session =
      connected: false
      connecting: false

    Session =

      before: ( source ) ->
        for await context from source
          yield { context..., session... }
        return

      after: ( source ) ->
        for await context from source
          if context.data?.name == "connect"
            session.connecting = true
          yield context
        return

    do ->
      for await event from presenceSubscription
        switch event.name
          when "connect"
            session.connected = true
            session.connecting = false
          when "disconnect", "rejected"
            session.connected = false
            session.connecting = false
      return

    flow = Flow.make
      flows: config.flows ? {}
      router: router
      navigation: navigationTarget
      before: pipe [ Session.before, config.before ]
      after: pipe [ Session.after, config.after ]
      onDisconnect: config.onDisconnect
      identity: config.identity

    await flow.start config.initialTarget

    dispose = ->
      if ( !presence.closed ) && ( !presenceSubscription.closed )
        presence.unsubscribe presenceSubscription
      flow.dispose()

    {
      emit: flow.emit
      navigate: flow.navigate
      dispose: dispose
      flow: flow
      presence: presence
    }

export { Router, Flow }
export default Router
