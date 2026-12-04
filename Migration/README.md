# Garuda migration verification

The production API is implemented under `Sources/App`. `GarudaProbe` is the isolated feasibility experiment used before the port; it is excluded from the production image and does not implement the business API.

`api-contract-baseline.json` records the pre-migration YAML contract, including 42 operation IDs, paths, authentication requirements, parameters, bodies, and responses. The source SHA-256 is included. It is a frozen comparison artifact, not an input to the server or OpenAPI generation.

The capture command used before removing the old source was:

```sh
ruby scripts/capture-api-contract.rb public/documents/openapi.yml > Migration/api-contract-baseline.json
```

For current verification, use the root package with PostgreSQL, Valkey, and the OpenTelemetry Collector running:

```sh
swift build --force-resolved-versions
swift test --force-resolved-versions
swift format lint -r -p -s Sources Tests Package.swift
swift run --skip-build App --openapi > /tmp/openapi.json
python3 scripts/check-api-operation-coverage.py /tmp/openapi.json
python3 scripts/validate-openapi.py /tmp/openapi.json
python3 scripts/check-openapi-artifact.py /tmp/openapi.json public/documents/openapi.json
python3 -m unittest discover -s scripts -p 'test_*.py'
```

The coverage checker checks operation IDs, route paths/methods, security, and response status coverage. The structural checker checks local references, path parameters, success responses, and security definitions. These checks do not replace HTTP behavior tests or a full OpenAPI standards validator. `App --openapi` also fails on incomplete Garuda-inferred schemas.

The port retains existing signed WebAuthn and router assertions and adds distributed refresh/rate-limit checks, authorization and capacity races, transaction rollback, UUID/date/bytes roundtrips, pre-1970 timestamps, and actual database-error telemetry redaction. Synthetic credentials and records are used throughout.

CI also runs `python3 scripts/check-graceful-telemetry.py` with the Compose services. A separate process uses a one-hour metrics interval, handles a real request, and receives SIGTERM before its first periodic export. The Collector must receive its final HTTP metrics. A second process verifies a clean exit with an unavailable Collector.

The server drains for up to eight seconds, then gives telemetry one second for graceful shutdown and 500 ms for cancellation. This leaves a margin within [Cloud Run's ten-second shutdown window](https://docs.cloud.google.com/run/docs/container-contract#instance-shutdown). Service Lifecycle deliberately terminates the process if an SDK ignores the final cancellation deadline. An unreachable Collector cannot receive telemetry, but it must not prevent normal shutdown.

No schema migration is introduced. The static-musl experiment failed in pinned Vega's libc imports; the supported glibc image is the deployment target. Docker and Atlas CLIs were unavailable on the development host. The installed Apple `container` CLI provided local Linux service/build checks; Docker Compose and Atlas remain verified by their GitHub Actions workflows. The actual CI, review, image, and deployment results belong in the migration PR and must not be inferred from this document.
