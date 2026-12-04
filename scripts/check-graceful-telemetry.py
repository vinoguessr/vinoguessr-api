#!/usr/bin/env python3
"""Verify final metrics export on SIGTERM, before the first periodic export."""
import re
import subprocess
import time
import urllib.error
import urllib.request
import uuid


def contains_metric_resource(log, service):
    markers = list(re.finditer(r"Resource(Spans|Metrics|Logs?)\s+#\d+", log))
    for index, marker in enumerate(markers):
        end = markers[index + 1].start() if index + 1 < len(markers) else len(log)
        block = log[marker.start():end]
        if marker.group(1) == "Metrics" and f"service.name: Str({service})" in block:
            if "http.server.request.count" in block and "http.server.request.duration" in block:
                return True
    return False


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def probe(collector_available):
    name = "vinoguessr-shutdown-" + uuid.uuid4().hex[:12]
    command = [
        "docker", "compose", "run", "--detach", "--no-deps", "--name", name,
        "--publish", "127.0.0.1:18080:8080",
        "--env", "OTEL_SERVICE_NAME=" + name,
        "--env", "OTEL_METRIC_EXPORT_INTERVAL=3600000",
    ]
    if not collector_available:
        command += ["--env", "OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:1"]
    command += [
        "swift", "bash", "-lc",
        'exec "$(swift build --show-bin-path)/App" --hostname 0.0.0.0 --port 8080 --env develop',
    ]
    container = subprocess.check_output(command, text=True).strip().splitlines()[-1]
    if not re.fullmatch(r"[a-f0-9]{64}", container):
        raise RuntimeError("Docker did not return a container ID")
    try:
        for attempt in range(60):
            try:
                with urllib.request.urlopen("http://127.0.0.1:18080/health", timeout=1) as response:
                    if response.status == 200:
                        break
            except (OSError, urllib.error.HTTPError):
                pass
            if attempt == 59:
                raise RuntimeError("Shutdown probe did not become ready")
            time.sleep(0.5)
        request = urllib.request.Request(
            "http://127.0.0.1:18080/challenge/authentication", method="POST",
            headers={"CF-Connecting-IP": "198.51.100.247"},
        )
        with urllib.request.urlopen(request, timeout=5) as response:
            if response.status != 200:
                raise RuntimeError("Shutdown probe request failed")
        # A one-hour metric interval prevents the periodic timer satisfying this check.
        subprocess.run(["docker", "stop", "--time", "10", container], check=True, stdout=subprocess.DEVNULL)
        if int(run("docker", "inspect", "--format", "{{.State.ExitCode}}", container)) != 0:
            raise RuntimeError("SIGTERM did not produce a clean exit")
        if collector_available:
            for _ in range(15):
                log = run("docker", "compose", "logs", "--no-color", "otel-collector")
                if contains_metric_resource(log, name):
                    print("SIGTERM exported final HTTP metrics before the periodic timer")
                    break
                time.sleep(1)
            else:
                raise RuntimeError("Collector did not receive the final HTTP metrics")
        else:
            print("SIGTERM exited cleanly with an unavailable Collector")
    finally:
        subprocess.run(["docker", "rm", "--force", container], check=True, stdout=subprocess.DEVNULL)


if __name__ == "__main__":
    probe(collector_available=True)
    probe(collector_available=False)
