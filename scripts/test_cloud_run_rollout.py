import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import subprocess
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('rollout', Path(__file__).with_name('cloud-run-rollout.py'))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
IMAGE = 'registry.example/app@sha256:' + 'a' * 64
BASE = 'https://api.example.com/__candidate'


class Cloud:
    service = 'api'

    def __init__(self):
        self.state = {'status': {'traffic': [{'revisionName': 'old', 'percent': 100}]}}
        self.calls = []

    def describe(self):
        return copy.deepcopy(self.state)

    def call(self, *args):
        self.calls.append(args)
        if args[:2] == ('services', 'update'):
            assert args.index('--no-traffic') < args.index('--container=app')
            assert args.index('--tag=candidate') < args.index('--container=app')
            self.state['status']['traffic'].append({'tag': 'candidate', 'revisionName': 'new'})
        elif args[:2] == ('revisions', 'describe'):
            return {'spec': {'containers': [{'name': 'app', 'image': IMAGE}]}}
        elif args[:2] == ('services', 'update-traffic'):
            self.state['status']['traffic'] = [{'tag': 'candidate', 'revisionName': 'new', 'percent': 100}]
        return self.describe()


class ImageResolutionTests(unittest.TestCase):
    def inspect(self, manifest, suffix=b'', wrong_hash=False):
        raw = json.dumps(manifest).encode()
        image = 'registry.example/app@sha256:' + hashlib.sha256(raw).hexdigest()
        if wrong_hash:
            image = IMAGE
        with patch.object(module.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, raw + suffix, b'')):
            return module.resolve_image(image), image

    def index(self):
        return {'schemaVersion': 2, 'mediaType': 'application/vnd.oci.image.index.v1+json',
                'manifests': [{'mediaType': 'application/vnd.oci.image.manifest.v1+json',
                               'digest': 'sha256:' + 'b' * 64,
                               'platform': {'os': 'linux', 'architecture': 'amd64'}}]}

    def test_resolves_platform_digest_from_verified_parent(self):
        manifest = self.index()
        manifest['manifests'].append({'platform': {'os': 'unknown', 'architecture': 'unknown'},
                                     'annotations': {'vnd.docker.reference.type': 'attestation-manifest'}})
        for suffix in [b'', b'\n']:
            resolved, _ = self.inspect(manifest, suffix)
            self.assertEqual(resolved, 'registry.example/app@sha256:' + 'b' * 64)

    def test_direct_manifest_keeps_reviewed_digest(self):
        resolved, image = self.inspect({'schemaVersion': 2, 'mediaType': next(iter(module.IMAGE_MANIFESTS))})
        self.assertEqual(resolved, image)

    def test_rejects_unverified_or_ambiguous_manifests(self):
        with self.assertRaises(module.RolloutError):
            self.inspect(self.index(), wrong_hash=True)
        with self.assertRaises(module.RolloutError):
            self.inspect(self.index(), b'\n\n')
        variants = []
        missing = self.index(); missing['manifests'] = []; variants.append(missing)
        duplicate = self.index(); duplicate['manifests'] *= 2; variants.append(duplicate)
        invalid = self.index(); invalid['manifests'][0]['digest'] = 'sha256:invalid'; variants.append(invalid)
        arm = self.index(); arm['manifests'][0]['platform']['architecture'] = 'arm64'; variants.append(arm)
        nested = self.index(); nested['manifests'][0]['mediaType'] = 'application/vnd.oci.image.index.v1+json'; variants.append(nested)
        unknown = self.index(); unknown['mediaType'] = 'unknown'; variants.append(unknown)
        schema = self.index(); schema['schemaVersion'] = 1; variants.append(schema)
        attestation = self.index(); attestation['manifests'][0]['annotations'] = {'vnd.docker.reference.type': 'attestation-manifest'}; variants.append(attestation)
        for manifest in variants:
            with self.subTest(manifest=manifest), self.assertRaises(module.RolloutError):
                self.inspect(manifest)


class CloudRunRolloutTests(unittest.TestCase):
    def test_ga_cli_keeps_service_and_common_flags_before_container_scope(self):
        cloud = module.CloudRun('synthetic-project', 'us-central1', 'synthetic-service')
        with patch.object(module.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, '{}', '')) as run:
            cloud.call('services', 'update', cloud.service, '--no-traffic', '--tag=candidate',
                       '--container=app', '--image=' + IMAGE)
        argv = run.call_args.args[0]
        boundary = argv.index('--container=app')
        for flag in ['--project=synthetic-project', '--region=us-central1', '--format=json',
                     '--quiet', '--no-traffic', '--tag=candidate']:
            self.assertLess(argv.index(flag), boundary)
        self.assertEqual(argv[boundary + 1:], ['--image=' + IMAGE])

    def test_cli_diagnostics_classify_failure_without_exposing_stderr(self):
        stderr = 'unrecognized arguments: --tag=candidate Bearer synthetic-secret'
        cloud = module.CloudRun('synthetic-project', 'us-central1', 'synthetic-service')
        with patch.object(module.subprocess, 'run', return_value=subprocess.CompletedProcess([], 2, '', stderr)):
            with self.assertRaises(module.RolloutError) as error:
                cloud.call('services', 'update', cloud.service)
        self.assertIn('exit 2, invalid_cli_arguments', str(error.exception))
        self.assertNotIn('synthetic-secret', str(error.exception))
        self.assertNotIn('Bearer', str(error.exception))

    def test_promotes_exact_revision_only_after_candidate_check(self):
        cloud = Cloud()
        def verify(base, expected, revision):
            self.assertEqual(module.traffic(cloud.describe()), {'old': 100})
            self.assertEqual(base, BASE)
        with tempfile.TemporaryDirectory() as folder:
            snapshot = Path(folder) / 'rollback.json'
            module.rollout(cloud, IMAGE, BASE, {}, snapshot, verify, resolve=lambda image: image)
            self.assertEqual(json.loads(snapshot.read_text())['traffic'], {'old': 100})
        self.assertIn('--to-revisions=new=100', cloud.calls[-1])

    def test_resolved_child_is_deployed_and_checked_exactly(self):
        cloud = Cloud()
        parent = 'registry.example/app@sha256:' + 'c' * 64
        with tempfile.TemporaryDirectory() as folder:
            snapshot = Path(folder) / 'rollback'
            module.rollout(cloud, parent, BASE, {}, snapshot, lambda *args: None,
                           resolve=lambda image: IMAGE)
            record = json.loads(snapshot.read_text())
            self.assertEqual(record['parentImage'], parent)
            self.assertEqual(record['platformImage'], IMAGE)
        self.assertIn('--image=' + IMAGE, cloud.calls[0])

    def test_resolution_failure_never_mutates_cloud_run(self):
        cloud = Cloud()
        def fail(image):
            raise module.RolloutError('invalid manifest')
        with tempfile.TemporaryDirectory() as folder, self.assertRaises(module.RolloutError):
            module.rollout(cloud, IMAGE, BASE, {}, Path(folder) / 'rollback', resolve=fail)
        self.assertEqual(cloud.calls, [])

    def test_unexpected_revision_image_prevents_http_and_promotion(self):
        cloud = Cloud()
        with tempfile.TemporaryDirectory() as folder, self.assertRaisesRegex(module.RolloutError, 'reviewed image'):
            module.rollout(cloud, IMAGE, BASE, {}, Path(folder) / 'rollback',
                           lambda *args: self.fail('HTTP must not run'),
                           resolve=lambda image: 'registry.example/app@sha256:' + 'd' * 64)
        self.assertFalse(any(c[:2] == ('services', 'update-traffic') for c in cloud.calls))

    def test_failed_candidate_leaves_old_revision_serving(self):
        cloud = Cloud()
        def fail(*args):
            raise module.RolloutError('unhealthy')
        with tempfile.TemporaryDirectory() as folder, patch.object(module.time, 'sleep'):
            with self.assertRaises(module.RolloutError):
                module.rollout(cloud, IMAGE, BASE, {}, Path(folder) / 'rollback', fail, resolve=lambda image: image)
        self.assertEqual(module.traffic(cloud.describe()), {'old': 100})
        self.assertFalse(any(c[:2] == ('services', 'update-traffic') for c in cloud.calls))

    def test_out_of_band_traffic_change_prevents_promotion(self):
        cloud = Cloud()
        def change(*args):
            cloud.state['status']['traffic'][0]['revisionName'] = 'operator-selected'
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaisesRegex(module.RolloutError, 'changed during'):
                module.rollout(cloud, IMAGE, BASE, {}, Path(folder) / 'rollback', change, resolve=lambda image: image)
        self.assertFalse(any(c[:2] == ('services', 'update-traffic') for c in cloud.calls))

    def test_invalid_candidate_urls_fail_before_any_update(self):
        for url in ['http://api.example/__candidate', 'https://api.example/',
                    'https://candidate.run.app/__candidate', 'https://user:pass@api.example/__candidate']:
            with self.subTest(url=url), self.assertRaises(module.RolloutError):
                module.candidate_url(url)

    def test_http_checks_are_synthetic_and_do_not_create_business_records(self):
        paths = []
        expected = {'paths': {}}
        def http(base, path, method='GET'):
            paths.append((method, path))
            if path == '/health': return 200, b'', {}
            if path == '/documents/openapi.json': return 200, json.dumps(expected).encode(), {'x-vinoguessr-revision': 'new'}
            if path == '/me': return 401, b'', {'x-vinoguessr-revision': 'new'}
            if path.startswith('/users?ids='): return 200, b'[]', {'x-vinoguessr-revision': 'new'}
            if path == '/challenge/authentication': return 200, json.dumps('a' * 32).encode(), {'x-vinoguessr-revision': 'new'}
            raise AssertionError('Unexpected route')
        module.smoke(BASE, expected, 'new', http)
        self.assertEqual([p for m,p in paths if m == 'POST'], ['/challenge/authentication'])

    def test_mixed_backend_revisions_are_rejected(self):
        def mixed(base, path, method='GET'):
            if path == '/health': return 200, b'', {}
            if path == '/documents/openapi.json': return 200, b'{}', {'x-vinoguessr-revision': 'new'}
            if path == '/me': return 401, b'', {'x-vinoguessr-revision': 'new'}
            return 200, b'[]', {'x-vinoguessr-revision': 'old'}
        with self.assertRaisesRegex(module.RolloutError, 'different revision'):
            module.smoke(BASE, {}, 'new', mixed)

    def test_stale_candidate_response_is_rejected(self):
        def stale(base, path, method='GET'):
            return 200, b'{}', {'x-vinoguessr-revision': 'previous-candidate'}
        with self.assertRaisesRegex(module.RolloutError, 'different revision'):
            module.smoke(BASE, {}, 'new', stale)

    def test_old_contract_cannot_pass_candidate_probe(self):
        with self.assertRaisesRegex(module.RolloutError, 'OpenAPI differs'):
            module.smoke(BASE, {'paths': {'/new': {}}}, 'new', lambda *args: (200, b'{}', {'x-vinoguessr-revision': 'new'}))


if __name__ == '__main__':
    unittest.main()
