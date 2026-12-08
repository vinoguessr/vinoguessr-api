#!/usr/bin/env python3
"""Verify an unallocated Cloud Run candidate before assigning service traffic."""
import hashlib
import json
import re
import os
from pathlib import Path
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid


class RolloutError(Exception):
    pass


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, request, file, code, message, headers, url):
        return None


def candidate_url(value):
    parsed = urllib.parse.urlsplit(value)
    if (parsed.scheme != 'https' or not parsed.hostname or parsed.username or parsed.password
            or parsed.query or parsed.fragment or parsed.path.rstrip('/') != '/__candidate'
            or parsed.hostname.endswith('.run.app')):
        raise RolloutError('CANDIDATE_BASE_URL must be the HTTPS load-balancer /__candidate URL')
    return value.rstrip('/')


def traffic(service):
    result = {}
    for item in service.get('status', {}).get('traffic', []):
        percent = item.get('percent', 0)
        if percent:
            revision = item.get('revisionName')
            if not revision:
                raise RolloutError('Traffic has no resolved revision name')
            result[revision] = result.get(revision, 0) + percent
    if sum(result.values()) != 100:
        raise RolloutError('Existing traffic must total 100 percent')
    return result


def tagged_revision(service):
    matches = [t['revisionName'] for t in service.get('status', {}).get('traffic', [])
               if t.get('tag') == 'candidate' and t.get('revisionName')]
    if len(matches) != 1:
        raise RolloutError('Candidate tag must resolve to exactly one revision')
    return matches[0]


def request(base, path, method='GET'):
    req = urllib.request.Request(base + path, method=method, headers={'Cache-Control': 'no-cache'})
    try:
        response = urllib.request.build_opener(NoRedirect()).open(req, timeout=15)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        body = response.read(1_048_577)
        if len(body) > 1_048_576:
            raise RolloutError('Candidate response exceeds the verification limit')
        return response.code, body, response.headers


def smoke(base, expected, revision, http=request):
    if http(base, '/health')[0] != 200:
        raise RolloutError('Candidate health check failed')
    def checked(path, method='GET'):
        status, body, headers = http(base, path, method)
        if headers.get('x-vinoguessr-revision') != revision:
            raise RolloutError('Candidate HTTP response came from a different revision')
        return status, body
    # Garuda serves this reviewed artifact through its static-file path.
    status, body, _ = http(base, '/documents/openapi.json')
    if status != 200 or json.loads(body) != expected:
        raise RolloutError('Candidate OpenAPI differs from the reviewed artifact')
    if checked('/me')[0] != 401:
        raise RolloutError('Candidate must reject an unauthenticated session')
    status, body = checked('/users?ids=' + str(uuid.uuid4()))
    if status != 200 or json.loads(body) != []:
        raise RolloutError('Candidate PostgreSQL and cache lookup failed')
    status, body = checked('/challenge/authentication', 'POST')
    challenge = json.loads(body) if status == 200 else None
    if not isinstance(challenge, str) or len(challenge) < 16:
        raise RolloutError('Candidate Valkey challenge issuance failed')


class CloudRun:
    def __init__(self, project, region, service):
        self.project, self.region, self.service = project, region, service

    def call(self, *args):
        command = ['gcloud', 'run', *args[:3], '--project=' + self.project,
                   '--region=' + self.region, '--format=json', '--quiet', *args[3:]]
        result = subprocess.run(command, capture_output=True, text=True)
        if result.returncode:
            categories = {
                'unrecognized arguments': 'invalid_cli_arguments',
                'PERMISSION_DENIED': 'permission_denied',
                'UNAUTHENTICATED': 'unauthenticated',
                'INVALID_ARGUMENT': 'invalid_request',
                'NOT_FOUND': 'not_found',
            }
            category = next((label for marker, label in categories.items() if marker in result.stderr), 'unknown')
            raise RolloutError('Cloud Run command failed: ' + ' '.join(args[:2])
                               + f' (exit {result.returncode}, {category})')
        return json.loads(result.stdout)

    def describe(self):
        return self.call('services', 'describe', self.service)


IMAGE_MANIFESTS = {'application/vnd.oci.image.manifest.v1+json',
                   'application/vnd.docker.distribution.manifest.v2+json'}
IMAGE_INDEXES = {'application/vnd.oci.image.index.v1+json',
                 'application/vnd.docker.distribution.manifest.list.v2+json'}


def resolve_image(image):
    match = re.fullmatch(r'([^@\s]+)@(sha256:[0-9a-f]{64})', image)
    if not match:
        raise RolloutError('Candidate image must use an immutable SHA256 digest')
    result = subprocess.run(['docker', 'buildx', 'imagetools', 'inspect', '--raw', image],
                            capture_output=True, timeout=60)
    if result.returncode:
        raise RolloutError('Candidate image manifest inspection failed')
    raw = result.stdout
    digest = match[2].removeprefix('sha256:')
    if hashlib.sha256(raw).hexdigest() != digest:
        # Accept one output newline only when removing it verifies the original digest.
        if not raw.endswith(b'\n') or hashlib.sha256(raw[:-1]).hexdigest() != digest:
            raise RolloutError('Candidate manifest does not match the reviewed digest')
        raw = raw[:-1]
    manifest = json.loads(raw)
    if manifest.get('schemaVersion') != 2:
        raise RolloutError('Unsupported candidate manifest schema')
    media_type = manifest.get('mediaType')
    if media_type in IMAGE_MANIFESTS:
        return image
    if media_type not in IMAGE_INDEXES:
        raise RolloutError('Unsupported candidate manifest type')
    matches = [item for item in manifest.get('manifests', [])
               if item.get('platform', {}).get('os') == 'linux'
               and item.get('platform', {}).get('architecture') == 'amd64'
               and item.get('annotations', {}).get('vnd.docker.reference.type') != 'attestation-manifest']
    if len(matches) != 1:
        raise RolloutError('Candidate index must contain exactly one Linux amd64 image')
    child = matches[0]
    if (child.get('mediaType') not in IMAGE_MANIFESTS
            or not re.fullmatch(r'sha256:[0-9a-f]{64}', child.get('digest', ''))):
        raise RolloutError('Unsupported candidate platform image descriptor')
    return match[1] + '@' + child['digest']


def rollout(cloud, image, base, expected, snapshot, verify=smoke, resolve=resolve_image):
    base = candidate_url(base)
    parent_image = image
    image = resolve(image)
    original = cloud.describe()
    previous = traffic(original)
    containers = original.get('spec', {}).get('template', {}).get('spec', {}).get('containers', [])
    record = {'parentImage': parent_image, 'platformImage': image, 'traffic': previous, 'containers': [
        {'name': c.get('name'), 'image': c.get('image'), 'secretReferences': [
            e['valueFrom']['secretKeyRef'] for e in c.get('env', [])
            if e.get('valueFrom', {}).get('secretKeyRef')]} for c in containers]}
    snapshot.write_text(json.dumps(record, indent=2) + '\n')
    snapshot.chmod(0o600)
    cloud.call('services', 'update', cloud.service, '--no-traffic', '--tag=candidate',
               '--container=app', '--image=' + image)
    candidate = cloud.describe()
    revision = tagged_revision(candidate)
    if traffic(candidate) != previous:
        raise RolloutError('Traffic changed before candidate verification')
    details = cloud.call('revisions', 'describe', revision)
    images = [c.get('image') for c in details.get('spec', {}).get('containers', []) if c.get('name') == 'app']
    if images != [image]:
        raise RolloutError('Candidate revision does not contain the reviewed image digest')
    # Tag/backend routing can take time to converge. Each attempt stays on the candidate path.
    for attempt in range(6):
        try:
            verify(base, expected, revision)
            break
        except (RolloutError, urllib.error.URLError, ValueError):
            if attempt == 5:
                raise RolloutError('Candidate HTTP verification failed; serving traffic was not promoted') from None
            time.sleep(5)
    current = cloud.describe()
    if traffic(current) != previous or tagged_revision(current) != revision:
        raise RolloutError('Cloud Run changed during verification; refusing promotion')
    cloud.call('services', 'update-traffic', cloud.service, '--to-revisions=' + revision + '=100')
    if traffic(cloud.describe()) != {revision: 100}:
        raise RolloutError('Promotion is not confirmed; use the recorded rollback allocations')
    print('Verified candidate and promoted revision ' + revision)


def main():
    root = Path(__file__).resolve().parents[1]
    cloud = CloudRun(os.environ['PROJECT_ID'], os.environ['REGION'], os.environ['SERVICE'])
    expected = json.loads((root / 'public/documents/openapi.json').read_text())
    snapshot = Path(os.environ['RUNNER_TEMP']) / 'cloud-run-rollback.json'
    try:
        rollout(cloud, os.environ['CANDIDATE_IMAGE'], os.environ['CANDIDATE_BASE_URL'], expected, snapshot)
    finally:
        if snapshot.exists() and os.environ.get('GITHUB_STEP_SUMMARY'):
            record = json.loads(snapshot.read_text())
            allocations = record['traffic']
            command = ','.join(f'{name}={percent}' for name, percent in sorted(allocations.items()))
            with Path(os.environ['GITHUB_STEP_SUMMARY']).open('a') as summary:
                summary.write('### Verified image selection\n\n```text\n' + record['parentImage'] + '\n'
                              + record['platformImage'] + '\n```\n\n')
                summary.write('### Rollback traffic allocations\n\n```text\n--to-revisions=' + command + '\n```\n')



if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print(str(error) if isinstance(error, RolloutError) else 'Rollout failed: ' + type(error).__name__, file=sys.stderr)
        raise SystemExit(1)
