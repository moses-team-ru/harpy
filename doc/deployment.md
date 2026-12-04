# Deploy a Harpy application

[Documentation](README.md) · [Server configuration](server.md) ·
[Security checklist](../skills/harpy-development/references/security.md)

## Dockerfile

This example assumes the scaffolded project is named `my_api`. Adjust
`bin/my_api.dart` and the executable name to match your project. Harpy
uses native SQLite assets, so copy the entire Dart CLI bundle.

```dockerfile
FROM dart:stable AS build
WORKDIR /source
COPY pubspec.* ./
RUN dart pub get
COPY . .
RUN dart build cli --target=bin/my_api.dart --output=/release

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /release/bundle/ /app/
WORKDIR /app
ENV HOST=0.0.0.0 PORT=3000
USER 65532:65532
EXPOSE 3000
ENTRYPOINT ["/app/bin/my_api", "serve"]
```

Exclude development caches, local credentials, and local database files
from the build context. If your application uses a local SQLite database,
configure its path on a writable mounted volume accessible to the non-root
runtime user.

## Health and production settings

- Probe the generated application's `/health` over HTTP from the host or
  orchestrator. A minimal runtime image does not require a bundled shell or
  `curl`.
- Pass database credentials and other secrets through the deployment's
  secret store. Configure HTTPS at a trusted proxy or with the
  [server TLS settings](server.md#basic-https-setup).
- Review connection and request handling in
  [server configuration](server.md) and use the
  [security checklist](../skills/harpy-development/references/security.md)
  before granting public access.
