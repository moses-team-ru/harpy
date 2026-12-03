## Context

`Harpy.use` already wraps the full application handler. `Router.mount` flattens the child routes into the parent registration order, which the current matching algorithm relies on.

## Goals / Non-Goals

- Apply router middleware to the route selected by the existing matcher.
- Preserve flattened route precedence and existing path and response behavior.
- Keep changes to route pattern syntax and global CORS behavior outside this change.

## Decisions

Retain the middleware chain associated with each mounted route, ordered from the outer router through descendants. Wrap the matched route with that chain. Application middleware remains outside route matching. A router with no matched route returns the usual 404. Capture child middleware at mount time alongside the child routes.
