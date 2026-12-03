## ADDED Requirements

### Requirement: Expose registered tools over MCP
Harpy SHALL expose an MCP Streamable HTTP endpoint only when explicitly configured. The endpoint SHALL support discovery and calls for registered read-only tools on MCP revision `2026-07-28`.

#### Scenario: The application starts with no MCP configuration
- **WHEN** Harpy starts with the default HTTP configuration
- **THEN** it exposes no MCP endpoint

#### Scenario: A configured MCP client invokes a registered tool
- **WHEN** a compatible client discovers and calls an authorized registered tool
- **THEN** the endpoint returns a protocol response containing its validated structured result

#### Scenario: A request has invalid transport metadata
- **WHEN** a supplied Origin is invalid or required MCP metadata conflicts with the request body
- **THEN** the server rejects the request according to the transport rules without invoking a tool

### Requirement: Enforce access before execution
The MCP integration SHALL verify identity independently of tool arguments and authorize every invocation against the registered tool and requested resource.

#### Scenario: The caller lacks access to a resource
- **WHEN** an authenticated caller requests data for a resource outside their authorized scope
- **THEN** the call is denied before the business operation runs

#### Scenario: A token targets another resource server
- **WHEN** a remote caller presents a token with an audience that excludes this MCP server
- **THEN** the request fails authentication and does not invoke a tool

### Requirement: Validate and bound tool calls
The integration SHALL validate tool arguments and structured outputs against their declared schemas. It SHALL apply configured request and response size, rate, concurrency, and deadline limits.

#### Scenario: Invalid tool arguments
- **WHEN** arguments do not match the tool's input schema
- **THEN** the protocol reports validation failure without running the tool handler

#### Scenario: The execution budget is exhausted
- **WHEN** the caller exceeds its rate or concurrency limit
- **THEN** the server rejects the call without starting it

#### Scenario: A tool returns an invalid result
- **WHEN** a tool returns a result that violates its schema or response size limit
- **THEN** the server returns a tool error without the invalid result

### Requirement: Audit tool outcomes
The integration SHALL emit an audit event for each tool call attempt without including credentials, argument values, or result data by default.

#### Scenario: A tool call is denied
- **WHEN** tool policy denies a call
- **THEN** the audit event records the tool, trace identifier, caller reference when available, and outcome
