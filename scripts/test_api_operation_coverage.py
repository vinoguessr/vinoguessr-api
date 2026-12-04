import copy
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    "coverage_check", Path(__file__).with_name("check-api-operation-coverage.py")
)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class OperationCoverageTests(unittest.TestCase):
    def setUp(self):
        self.baseline = {"operations": [{
            "operationId": "getMe", "method": "GET", "path": "/me",
            "security": [{"bearerAuth": []}], "responses": {"200": {}, "401": {}},
        }]}
        self.document = {"paths": {"/me": {"get": {
            "operationId": "getMe", "security": [{"bearerAuth": []}],
            "responses": {"200": {}, "401": {}},
        }}}}

    def test_complete_operation_is_accepted(self):
        self.assertEqual(module.check(self.baseline, self.document), [])

    def test_removed_operation_is_rejected(self):
        self.assertIn("Missing operation: getMe", module.check(self.baseline, {"paths": {}}))

    def test_removed_authentication_is_rejected(self):
        self.document["paths"]["/me"]["get"]["security"] = []
        self.assertIn("Changed security: getMe", module.check(self.baseline, self.document))

    def test_inherited_security_is_accepted(self):
        self.document["security"] = self.document["paths"]["/me"]["get"].pop("security")
        self.assertEqual(module.check(self.baseline, self.document), [])

    def test_removed_error_response_is_rejected(self):
        del self.document["paths"]["/me"]["get"]["responses"]["401"]
        self.assertIn("Missing responses: getMe: 401", module.check(self.baseline, self.document))

    def test_duplicate_identifier_is_rejected(self):
        self.document["paths"]["/other"] = copy.deepcopy(self.document["paths"]["/me"])
        self.assertIn("Duplicate operationId: getMe", module.check(self.baseline, self.document))

    def test_route_change_is_rejected(self):
        self.document["paths"]["/current-user"] = self.document["paths"].pop("/me")
        self.assertTrue(any("Changed route" in e for e in module.check(self.baseline, self.document)))

    def test_missing_identifier_is_rejected(self):
        del self.document["paths"]["/me"]["get"]["operationId"]
        self.assertTrue(any("Missing operationId" in e for e in module.check(self.baseline, self.document)))


if __name__ == "__main__":
    unittest.main()
