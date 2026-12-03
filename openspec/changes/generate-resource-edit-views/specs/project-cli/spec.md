## ADDED Requirements

### Requirement: Generate a protected edit view
When explicitly requested, the resource generator SHALL generate an editable browser form with a declared set of fields and reuse the same application update operation as the HTTP API.

#### Scenario: Validation rejects an editable field
- **WHEN** an authenticated user submits an invalid value in the generated form
- **THEN** the form returns field-level feedback without persisting the change

#### Scenario: An editable value contains markup
- **WHEN** the form renders a current or submitted value that contains markup
- **THEN** it displays the value as escaped text

#### Scenario: The caller attempts to edit a resource outside their scope
- **WHEN** the caller submits an update through the form or the API for a resource they cannot edit
- **THEN** both interfaces deny the update before persistence

#### Scenario: A browser submission lacks valid CSRF protection
- **WHEN** a browser form submission fails the configured CSRF check
- **THEN** the application rejects it before running the update operation
