# Add a Harpy HTTP resource

1. Find the route registration and handler conventions used by the project.
   Register methods using `Harpy` or a mounted router and return the existing
   response shape through the Harpy response API.
2. Validate input before writing data. Apply existing authentication and
   authorization middleware to the resource. Keep route registration, handler
   logic, and persistence in their existing layers.
3. If storage changes, use the Data workflow for the migration. Define the
   table and indexes separately from the HTTP handler.
4. Cover the successful request, invalid input, missing resources, and
   authorization where relevant. Use disposable storage in integration tests.
   Run `harpy verify` and inspect the diff against the acceptance criteria.

The framework checkout includes runnable examples under `example/`.
Inspect the actual public interfaces before adapting sample code.
