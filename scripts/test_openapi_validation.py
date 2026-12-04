import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("openapi_check", Path(__file__).with_name("validate-openapi.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class OpenAPIValidationTests(unittest.TestCase):
    def document(self):
        return {"openapi": "3.1.0", "paths": {"/users/{id}": {"get": {
            "operationId": "getUser", "parameters": [{"name": "id", "in": "path", "required": True}],
            "responses": {"200": {"description": "User"}},
        }}}}

    def test_resolves_escaped_json_pointer(self):
        document = self.document()
        document["components"] = {"schemas": {"a/b~c": {"type": "string"}}}
        document["test"] = {"$ref": "#/components/schemas/a~1b~0c"}
        self.assertEqual(module.validate(document), [])

    def test_missing_reference_fails(self):
        document = self.document()
        document["test"] = {"$ref": "#/components/schemas/absent"}
        self.assertTrue(any("Unresolved reference" in error for error in module.validate(document)))

    def test_missing_path_parameter_fails(self):
        document = self.document()
        document["paths"]["/users/{id}"]["get"]["parameters"] = []
        self.assertIn("Path parameter mismatch: getUser", module.validate(document))

    def test_missing_success_response_fails(self):
        document = self.document()
        document["paths"]["/users/{id}"]["get"]["responses"] = {"400": {"description": "Error"}}
        self.assertIn("Missing success response: getUser", module.validate(document))

    def test_undefined_security_scheme_fails(self):
        document = self.document()
        document["paths"]["/users/{id}"]["get"]["security"] = [{"unknown": []}]
        self.assertIn("Undefined security scheme: unknown", module.validate(document))
