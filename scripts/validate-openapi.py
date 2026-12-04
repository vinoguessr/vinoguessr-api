#!/usr/bin/env python3
"""Check local references and operation structure in the exported OpenAPI JSON.

App --openapi separately checks Garuda's inferred-schema diagnostics.
"""
import json
import re
import sys
from pathlib import Path


def validate(document):
    errors = []
    if document.get("openapi") != "3.1.0":
        errors.append("Expected OpenAPI 3.1.0")
    identifiers = set()

    def visit(value):
        if isinstance(value, dict):
            reference = value.get("$ref")
            if reference:
                if not reference.startswith("#/"):
                    errors.append(f"External reference is not bundled: {reference}")
                else:
                    target = document
                    try:
                        for key in reference[2:].split("/"):
                            target = target[key.replace("~1", "/").replace("~0", "~")]
                    except (KeyError, TypeError):
                        errors.append(f"Unresolved reference: {reference}")
            for child in value.values():
                visit(child)
        elif isinstance(value, list):
            for child in value:
                visit(child)

    visit(document)
    for path, item in document.get("paths", {}).items():
        for method, operation in item.items():
            if method not in {"get", "post", "put", "patch", "delete", "head", "options", "trace"}:
                continue
            name = operation.get("operationId")
            if not name or name in identifiers:
                errors.append(f"Missing or duplicate operationId: {method} {path}")
            identifiers.add(name)
            responses = operation.get("responses", {})
            if not any(status.startswith("2") for status in responses):
                errors.append(f"Missing success response: {name}")
            parameters = item.get("parameters", []) + operation.get("parameters", [])
            declared = {p.get("name") for p in parameters if p.get("in") == "path" and p.get("required")}
            if declared != set(re.findall(r"\{([^{}]+)\}", path)):
                errors.append(f"Path parameter mismatch: {name}")
            for requirement in operation.get("security", document.get("security", [])):
                for scheme in requirement:
                    if scheme not in document.get("components", {}).get("securitySchemes", {}):
                        errors.append(f"Undefined security scheme: {scheme}")
    return errors


if __name__ == "__main__":
    errors = validate(json.loads(Path(sys.argv[1]).read_text()))
    if errors:
        raise SystemExit("\n".join(errors))
    print("OpenAPI local references, operation IDs, paths, and security schemes verified")
