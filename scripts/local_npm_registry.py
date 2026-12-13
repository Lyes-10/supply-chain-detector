#!/usr/bin/env python3
"""Serve one locally packed npm package as a tiny read-only registry.

This replaces the Verdaccio instance that used to run on the Kali VM for the
demo. It implements just enough of the npm registry HTTP API for `npm pack` and
`npm install <package>` to work.
"""

import argparse
import base64
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlsplit


def build_package(package_dir):
    package_dir = os.path.abspath(package_dir)
    with open(os.path.join(package_dir, "package.json")) as f:
        manifest = json.load(f)

    tmpdir = tempfile.mkdtemp(prefix="local_npm_registry_")
    result = subprocess.run(
        ["npm", "pack", package_dir, "--pack-destination", tmpdir, "--silent"],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        shutil.rmtree(tmpdir, ignore_errors=True)
        raise RuntimeError(f"npm pack failed:\n{result.stderr}")

    tarball_name = result.stdout.strip().splitlines()[-1]
    tarball_path = os.path.join(tmpdir, tarball_name)
    if not os.path.exists(tarball_path):
        shutil.rmtree(tmpdir, ignore_errors=True)
        raise RuntimeError(f"npm pack did not create {tarball_name}")

    with open(tarball_path, "rb") as f:
        tarball_bytes = f.read()

    return {
        "tmpdir": tmpdir,
        "manifest": manifest,
        "tarball_name": tarball_name,
        "tarball_bytes": tarball_bytes,
        "shasum": hashlib.sha1(tarball_bytes).hexdigest(),
        "integrity": "sha512-" + base64.b64encode(
            hashlib.sha512(tarball_bytes).digest()
        ).decode("ascii"),
    }


def make_handler(package, base_url):
    name = package["manifest"]["name"]
    version = package["manifest"]["version"]

    metadata = dict(package["manifest"])
    metadata["dist"] = {
        "tarball": f"{base_url}/{name}/-/{package['tarball_name']}",
        "shasum": package["shasum"],
        "integrity": package["integrity"],
    }

    packument = {
        "_id": name,
        "name": name,
        "dist-tags": {"latest": version},
        "versions": {version: metadata},
        "time": {},
    }

    packument_json = json.dumps(packument).encode("utf-8")
    tarball_bytes = package["tarball_bytes"]
    tarball_name = package["tarball_name"]

    class RegistryHandler(BaseHTTPRequestHandler):
        def do_GET(self):
            path = unquote(urlsplit(self.path).path)
            if path in (f"/{name}", f"/{name}/"):
                self.send_json(packument_json)
            elif path == f"/{name}/-/{tarball_name}":
                self.send_bytes(tarball_bytes, "application/octet-stream")
            elif path == "/-/ping":
                self.send_json(b"{}")
            else:
                self.send_error(404, "Not found")

        def do_HEAD(self):
            path = unquote(urlsplit(self.path).path)
            if path in (f"/{name}", f"/{name}/"):
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(packument_json)))
                self.end_headers()
            elif path == f"/{name}/-/{tarball_name}":
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Length", str(len(tarball_bytes)))
                self.end_headers()
            else:
                self.send_error(404, "Not found")

        def do_POST(self):
            # npm may ask for a security audit; an empty result is fine.
            path = urlsplit(self.path).path
            length = int(self.headers.get("Content-Length", 0))
            self.rfile.read(length)
            if path == "/-/npm/v1/security/advisories/bulk":
                self.send_json(b"{}")
            else:
                self.send_error(404, "Not found")

        def send_json(self, payload):
            self.send_bytes(payload, "application/json")

        def send_bytes(self, payload, content_type):
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def log_message(self, fmt, *args):
            print(f"[registry] {self.address_string()} {fmt % args}", file=sys.stderr)

    return RegistryHandler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package-dir", required=True, help="Folder containing package.json")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=4873)
    args = parser.parse_args()

    try:
        package = build_package(args.package_dir)
    except (OSError, RuntimeError) as exc:
        print(f"[registry] {exc}", file=sys.stderr)
        return 1

    base_url = f"http://{args.host}:{args.port}"
    handler = make_handler(package, base_url)
    server = ThreadingHTTPServer((args.host, args.port), handler)

    def stop(_signum, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)

    print(
        f"[registry] serving {package['manifest']['name']}@{package['manifest']['version']} "
        f"at {base_url}",
        flush=True,
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        shutil.rmtree(package["tmpdir"], ignore_errors=True)
        print("[registry] stopped", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
