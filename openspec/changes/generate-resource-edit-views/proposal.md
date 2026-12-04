# Generate Resource Edit Views

## Why

A read-only resource proves that Harpy can generate a useful browser view. Internal tools also need predictable forms for editing a resource, with the same validation and access policy as the API.

## What Changes

- Extend the resource generator with an opt-in server-rendered edit form.
- Use a declared set of editable fields and reuse the application update operation across the browser and API.
- Test invalid input, unsafe markup, cross-tenant access, and unauthorized writes.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `project-cli` defines generation of protected edit views for a scaffolded resource.

## Impact

Affects the resource generator and example application. The generated browser form requires authenticated browser identity and protection against cross-site form submissions. End-user features such as custom layouts and a visual editor remain separate.

## Dependencies

The read-only scaffold supplies the resource conventions. This change ships
after the shared operation contract and browser identity/form contracts.
Attachment fields additionally need the staging and durable processing
contract. [Target architecture](../define-target-framework-architecture/design.md)
