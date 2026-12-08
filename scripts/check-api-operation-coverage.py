#!/usr/bin/env python3
"""Check generated OpenAPI against the frozen migration operation inventory.

This proves route coverage, not full schema or behavioral compatibility.
"""
import argparse
import json
from pathlib import Path

METHODS = {"get", "put", "post", "delete", "options", "head", "patch", "trace"}


def check(baseline, document):
    errors = []
    operations = {}
    for path, item in document.get("paths", {}).items():
        for method, operation in item.items():
            if method not in METHODS:
                continue
            identifier = operation.get("operationId")
            if not identifier:
                errors.append(f"Missing operationId: {method.upper()} {path}")
                continue
            if identifier in operations:
                errors.append(f"Duplicate operationId: {identifier}")
            operations[identifier] = (method.upper(), path, operation)
    for expected in baseline["operations"]:
        identifier = expected["operationId"]
        actual = operations.get(identifier)
        if actual is None:
            errors.append(f"Missing operation: {identifier}")
            continue
        method, path, operation = actual
        if (method, path) != (expected["method"], expected["path"]):
            errors.append(f"Changed route: {identifier}: {method} {path}")
        security = operation.get("security", document.get("security", []))
        if security != expected["security"]:
            errors.append(f"Changed security: {identifier}")
        missing = set(expected["responses"]) - set(operation.get("responses", {}))
        if missing:
            errors.append(f"Missing responses: {identifier}: {', '.join(sorted(missing))}")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("document", type=Path, help="Generated OpenAPI JSON")
    parser.add_argument(
        "--baseline", type=Path,
        default=Path(__file__).resolve().parents[1] / "Tests/Fixtures/api-contract-baseline.json",
    )
    args = parser.parse_args()
    baseline = json.loads(args.baseline.read_text())
    errors = check(baseline, json.loads(args.document.read_text()))
    if errors:
        parser.exit(1, "\n".join(errors) + "\n")
    print(f"Covered {len(baseline['operations'])} baseline operations")


if __name__ == "__main__":
    main()
