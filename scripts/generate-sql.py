#!/usr/bin/env python3
"""Generate GarudaPostgres query bindings with the pinned official sqlc binary."""
import hashlib
import io
from pathlib import Path
import platform
import subprocess
import tarfile
import urllib.request

VERSION = '1.31.1'
ARCHIVES = {
    ('Darwin', 'arm64'): ('darwin_arm64', '21602158c99eb1f2bae197a66abfb1941d1e9e50b23125bb193349c6b1acc71e', '7e63a8b2166f1103a2ad1d2e5d05d8fe3f13ca65ecf2774a2570b830d32055fd'),
    ('Linux', 'x86_64'): ('linux_amd64', '497ae4fcdfa64c5b0c311ffe4c2bd991e43991e82e5367792ed78bc2dca27354', '0496fbc18f603e2fbd10c752942d1389a1fa9bc3d18de7243ec00cccd611575f'),
}


def main():
    root = Path(__file__).resolve().parents[1]
    system = (platform.system(), platform.machine())
    if system not in ARCHIVES:
        raise SystemExit(f'Unsupported sqlc host: {system}; add an upstream archive and verified checksum')
    target, checksum, binary_checksum = ARCHIVES[system]
    cache = root / '.build' / 'tools' / f'sqlc-{VERSION}-{target}'
    binary = cache / 'sqlc'
    if not binary.exists():
        url = f'https://downloads.sqlc.dev/sqlc_{VERSION}_{target}.tar.gz'
        with urllib.request.urlopen(url, timeout=60) as response:
            archive = response.read()
        if hashlib.sha256(archive).hexdigest() != checksum:
            raise SystemExit('sqlc archive checksum mismatch')
        cache.mkdir(parents=True, exist_ok=True)
        with tarfile.open(fileobj=io.BytesIO(archive), mode='r:gz') as package:
            # Extract only the executable, never archive-controlled paths.
            content = package.extractfile('sqlc')
            if content is None:
                raise SystemExit('sqlc executable missing from archive')
            binary.write_bytes(content.read())
        binary.chmod(0o755)
    if hashlib.sha256(binary.read_bytes()).hexdigest() != binary_checksum:
        raise SystemExit('sqlc executable checksum mismatch; remove the cached tool and retry')
    subprocess.run([str(binary), 'generate'], cwd=root, check=True)
    subprocess.run(['swift', 'format', 'format', '-i', 'Sources/App/Generated/Queries.swift'], cwd=root, check=True)


if __name__ == '__main__':
    main()
