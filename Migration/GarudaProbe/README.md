# Garuda feasibility probe

This isolated package verifies Garuda 2.2.0 before replacing the application.
It is not the VinoGuessr API, does not migrate data, and does not connect to
PostgreSQL, Valkey, Cloudflare, or an OpenTelemetry collector.

Run from this directory:

```sh
swift build --force-resolved-versions
swift test --force-resolved-versions
swift run --force-resolved-versions GarudaProbe --openapi
```

The OpenAPI command registers the same routes without creating signing keys or
connecting to services. Tests exercise authentication through Garuda's HTTP/1
test transport and require issuer, audience, expiration, access-token purpose,
a UUID subject, and an Ed25519 signature from the configured key.

Running without `--openapi` starts a probe server with an ephemeral signing key.
That server deliberately cannot authenticate existing VinoGuessr tokens and
must never be deployed as the API. Its `/health` endpoint answers `ok`.

The package lock records all resolved revisions. Build and test results for
this probe do not establish that the root application has migrated or passed
its integration tests.
