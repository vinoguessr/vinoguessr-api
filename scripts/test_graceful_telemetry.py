import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    "telemetry_check", Path(__file__).with_name("check-graceful-telemetry.py")
)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class MetricResourceTests(unittest.TestCase):
    def test_recognizes_metrics_for_the_exact_probe_service(self):
        log = "ResourceMetrics #0\nservice.name: Str(probe-1)\nhttp.server.request.count\nhttp.server.request.duration"
        self.assertTrue(module.contains_metric_resource(log, "probe-1"))
        self.assertFalse(module.contains_metric_resource(log, "probe-10"))

    def test_does_not_confuse_earlier_metrics_with_later_probe_spans(self):
        log = (
            "ResourceMetrics #0\nservice.name: Str(other)\nhttp.server.request.count\nhttp.server.request.duration\n"
            "ResourceSpans #0\nservice.name: Str(probe-1)\n"
        )
        self.assertFalse(module.contains_metric_resource(log, "probe-1"))

    def test_requires_both_metrics(self):
        log = "ResourceMetrics #0\nservice.name: Str(probe-1)\nhttp.server.request.count"
        self.assertFalse(module.contains_metric_resource(log, "probe-1"))
