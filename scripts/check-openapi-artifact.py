#!/usr/bin/env python3
"""Require the published OpenAPI artifact to match the code-generated contract."""
import json
import sys
from pathlib import Path


def main():
    generated, published = (json.loads(Path(path).read_text()) for path in sys.argv[1:])
    if generated != published:
        raise SystemExit("OpenAPI changed: regenerate public/documents/openapi.json with App --openapi")
    print("Published OpenAPI matches the generated contract")


if __name__ == "__main__":
    main()
