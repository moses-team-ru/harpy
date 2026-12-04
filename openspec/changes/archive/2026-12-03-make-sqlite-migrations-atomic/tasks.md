## 1. Transactional SQLite migrations

- [x] 1.1 Execute schema callbacks and history writes inside a shared per-version transaction.
- [x] 1.2 Propagate history read failures for migration operations.
- [x] 1.3 Test apply and rollback failures, history write failures, and a successful retry against SQLite.
- [x] 1.4 Document the scope of transactional migrations and run Dart analysis, the test suite, and strict OpenSpec validation.
