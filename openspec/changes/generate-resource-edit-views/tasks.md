## 1. First edit form

- [x] 1.1 Confirm which edit workflow the read-only pilot leaves unresolved.
- [ ] 1.2 Add generated form templates and explicit editable fields to the resource generator.
- [x] 1.3 Reuse the application update operation and apply browser authentication and CSRF protection.
- [ ] 1.4 Verify browser and API behavior for allowed, invalid, and denied updates in the disposable fixture.

The protected ticket example shares one update operation across browser
and HTTP bindings. The resource generator still needs an opt-in editable
recipe and end-to-end tests of its generated browser and API surfaces.
