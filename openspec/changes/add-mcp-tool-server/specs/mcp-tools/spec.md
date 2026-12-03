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

### Requirement: Protect remote MCP with the OAuth resource server profile
Remote MCP SHALL require HTTPS and the OAuth resource server profile of the advertised revision. Harpy SHALL publish Protected Resource Metadata for its canonical MCP resource, validate tokens against configured issuer, audience, validity interval and scopes, and reject token passthrough.

#### Scenario: A remote request is missing a valid access token
- **WHEN** a remote caller omits the token, sends an expired token, or presents a token from an untrusted issuer
- **THEN** Harpy responds with HTTP 401 and the profile's bearer challenge containing the Protected Resource Metadata location
- **AND** Harpy withholds protected discovery and invocation

#### Scenario: An authenticated caller lacks a required scope
- **WHEN** a valid token lacks a scope required by the requested entry
- **THEN** Harpy returns HTTP 403 according to the OAuth profile without dispatching the entry

### Requirement: Configure supported client authorization modes explicitly
Interactive public clients SHALL use authorization code with PKCE through the configured external authorization server. A confidential machine profile SHALL be enabled only by explicit configuration and demonstrated interoperability for its grant or extension.

#### Scenario: An operator enables a confidential machine profile
- **WHEN** the configured grant or extension lacks interoperability evidence for the advertised revision and deployment
- **THEN** Harpy rejects the profile configuration

### Requirement: Validate and bound tool calls
The integration SHALL validate tool arguments and structured outputs against schemas projected from the shared application operation contracts. It SHALL apply configured request and response size, rate, concurrency, and deadline limits.

#### Scenario: Invalid tool arguments
- **WHEN** arguments do not match the tool's input schema
- **THEN** the protocol reports validation failure without running the tool handler

#### Scenario: The execution budget is exhausted
- **WHEN** the caller exceeds its rate or concurrency limit
- **THEN** the server rejects the call without starting it

#### Scenario: A tool returns an invalid result
- **WHEN** a tool returns a result that violates its schema or response size limit
- **THEN** the server returns a tool error without the invalid result

### Requirement: Isolate reviewed registry metadata from application data
The server SHALL advertise tools, resources, and prompts from a reviewed, immutable registration snapshot. It SHALL include source and trust context in supported content metadata or a documented structured result. Client-supplied content, database text, documents, and model output SHALL remain untrusted data. Those inputs SHALL have no authority over registration, descriptions, handler selection, or permissions.

#### Scenario: Operation data contains apparent instructions
- **WHEN** an authorized operation returns schema-valid content containing an apparent instruction or tool call
- **THEN** the content is returned as untrusted data with its provenance
- **AND** the registry, policies, and execution remain unchanged

### Requirement: Authorize resources and prompts independently
Harpy SHALL advertise resources and prompts only when separately enabled and verified for the selected revision. It SHALL filter discovery by principal and reauthorize each resource read and prompt retrieval. It SHALL validate prompt arguments and authorize any referenced application data before expanding the reviewed template.

#### Scenario: An earlier discovered entry is no longer authorized
- **WHEN** a caller requests a previously discovered resource or prompt after losing permission
- **THEN** the server denies access without returning resource data or expanded prompt content

### Requirement: Gate mutation tools on approved actions
Harpy SHALL expose a mutation tool only when the corresponding operation is registered through the approved-action service and its approval, idempotency, and outcome evidence controls are available. Read-only capabilities SHALL remain independently selectable.

#### Scenario: Deployment lacks the approved-action service
- **WHEN** a deployment configures a mutation tool without the required approved-action controls
- **THEN** Harpy rejects the mutation registration

### Requirement: Bound and correlate progress
Harpy SHALL advertise and send only progress behavior verified for the selected protocol revision and transport. Notifications SHALL be bounded, monotonic, payload-free, and correlated only to a token supplied by the active authorized request.

#### Scenario: A compatible request asks for progress
- **WHEN** an authorized active operation reaches a configured progress milestone and the client supplied a valid progress token on a supporting transport
- **THEN** the notification carries that token and its monotonic progress value
- **AND** the operation retains the same access policy, deadline, and audit identity

### Requirement: Audit MCP outcomes
The integration SHALL emit an audit event for each tool call, resource read, and prompt retrieval attempt without including credentials, argument values, or returned data by default.

#### Scenario: A tool call is denied
- **WHEN** tool policy denies a call
- **THEN** the audit event records the entry identifier, trace identifier, caller reference when available, and outcome
