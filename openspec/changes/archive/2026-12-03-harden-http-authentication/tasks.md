## 1. Credential validation

- [x] 1.1 Define typed validators on the public authentication entry points and require explicit approval.
- [x] 1.2 Test missing validators, rejected and malformed credentials, validation failures, excluded paths, and successful authentication.
- [x] 1.3 Test that failures in authenticated downstream handlers follow normal HTTP error handling.

## 2. Logging and compatibility

- [x] 2.1 Redact credential headers and verify that downstream headers are preserved.
- [x] 2.2 Document the callback migration and Basic Auth configuration in the middleware guide and changelog.
- [x] 2.3 Run Dart analysis, the test suite, and strict OpenSpec validation.
