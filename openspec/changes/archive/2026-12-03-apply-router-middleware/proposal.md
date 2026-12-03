# Apply Router Middleware

## Why

`Router.use` records middleware, but dispatch does not invoke it. Mounting a child copies its routes without preserving its middleware, which leaves route groups without the behavior applications configured.

## What Changes

- Invoke router middleware for matched routes in registration order.
- Preserve parent and child middleware scopes through mounts, including nested mounts.
- Keep route precedence, parameter decoding, and unmatched responses.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `middleware` defines when router middleware runs and how it composes with application middleware.

## Impact

Affects `Router.use`, `Router.mount`, and `Router.toHandler`. Previously registered router middleware will begin executing for its matched routes.
