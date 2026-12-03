# HTTP Routing

## Purpose

Define how Harpy dispatches HTTP requests and converts handler results into responses.

## Requirements

### Requirement: Match a registered route
The router SHALL invoke the first registered route that matches the request method and path.

#### Scenario: Resolve a named route parameter
- **WHEN** a GET request matches a pattern such as `/users/:id`
- **THEN** the handler receives the decoded path segment under `id` in the Harpy request parameters

#### Scenario: Resolve a path with a trailing slash
- **WHEN** a request ends in a single trailing slash after a non-root path
- **THEN** the router matches the path after removing that slash

#### Scenario: No route matches
- **WHEN** no registered route matches the request method and path
- **THEN** the router returns HTTP 404

### Requirement: Mount routes under a prefix
The router SHALL register the child router's existing routes under the supplied prefix.

#### Scenario: Dispatch a mounted route
- **WHEN** a router with a GET route at `/users` is mounted under `/api`
- **THEN** GET `/api/users` invokes the child route handler

### Requirement: Adapt HTTP handler results
The router SHALL pass through a Shelf response, serialize other non-null results as JSON, and produce an empty response for a null result.

#### Scenario: Return a map
- **WHEN** a handler returns a map
- **THEN** the router produces a JSON response

#### Scenario: Parse a malformed request body
- **WHEN** a route calls `Request.json()` with invalid JSON or a JSON value that is not an object
- **THEN** parsing raises a format exception and the router returns HTTP 400
