## ADDED Requirements

### Requirement: Apply middleware to a matched router scope
Router dispatch SHALL run middleware registered with `Router.use` for the matched route in registration order. Mounted routes SHALL run parent router middleware before child router middleware.

#### Scenario: Dispatch through a nested mount
- **GIVEN** application, parent router, and child router middleware are registered
- **WHEN** a request matches the mounted child route and each middleware forwards it
- **THEN** application middleware runs before parent middleware, child middleware, and the handler, in that order

#### Scenario: Dispatch to a sibling route
- **WHEN** a request matches a route outside a mounted child's scope
- **THEN** the child middleware is not invoked

#### Scenario: Return a middleware response
- **WHEN** middleware for the matched router returns a response without forwarding the request
- **THEN** that response is returned without invoking the route handler

#### Scenario: No route matches
- **WHEN** no route matches the request
- **THEN** the router returns HTTP 404 without invoking matched-route middleware
