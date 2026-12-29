#!/usr/bin/env python3
"""Sign Coder dashboard users in to the T3 Code web app.

Coder authenticates the workspace owner before a request reaches this
launcher. The launcher mints a single-use T3 Code pairing token and redirects
the browser to T3 Code's own /pair page on the T3 Code app's subdomain, where
the T3 Code client exchanges the token for a browser session.

Configuration comes from environment variables set by start.sh:

  T3_LAUNCHER_PORT     port to listen on (loopback only)
  T3_LAUNCHER_T3_BIN   path to the t3 executable
  T3_LAUNCHER_T3_PORT  port of the T3 Code server
  T3_LAUNCHER_SLUG     slug of the Coder app that points at this launcher
  T3_SERVER_SLUG       slug of the Coder app that points at T3 Code
  T3_WORKSPACE_NAME    Coder workspace name
  T3_OWNER_NAME        Coder workspace owner username
  T3CODE_HOME          optional T3 Code data directory
"""

import html
import json
import os
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LISTEN_PORT = int(os.environ["T3_LAUNCHER_PORT"])
T3_BIN = os.environ["T3_LAUNCHER_T3_BIN"]
T3_PORT = int(os.environ["T3_LAUNCHER_T3_PORT"])
LAUNCHER_SLUG = os.environ["T3_LAUNCHER_SLUG"].lower()
SERVER_SLUG = os.environ["T3_SERVER_SLUG"].lower()
WORKSPACE_NAME = os.environ["T3_WORKSPACE_NAME"].lower()
OWNER_NAME = os.environ["T3_OWNER_NAME"].lower()

PAIRING_TTL = "2m"
PAIRING_LABEL = "Coder dashboard"


def server_host(host):
    """Return the T3 Code app host for a launcher app host, or None.

    Coder names subdomain apps [prefix---]slug[--agent]--workspace--owner,
    followed by the rest of the wildcard pattern: ".apps.example.com" for
    *.apps.example.com, or "--apps.example.com" for *--apps.example.com.
    Coder names never contain "--", so the label splits cleanly. Requiring
    the workspace and owner names keeps the redirect, which carries a pairing
    token, on this workspace's own app hostnames.
    """
    label, sep, domain = host.partition(".")
    if not sep or not domain:
        return None
    prefix = ""
    if "---" in label:
        prefix, _, label = label.rpartition("---")
        prefix += "---"
    parts = label.lower().split("--")
    if parts[0] != LAUNCHER_SLUG:
        return None
    names = [WORKSPACE_NAME, OWNER_NAME]
    # Without an agent name the workspace follows the slug; with one, it
    # follows the agent. Anything after the owner is the wildcard suffix.
    if parts[1:3] != names and parts[2:4] != names:
        return None
    return prefix + "--".join([SERVER_SLUG] + parts[1:]) + "." + domain


def mint_pairing_token():
    result = subprocess.run(
        [T3_BIN, "auth", "pairing", "create", "--ttl", PAIRING_TTL,
         "--label", PAIRING_LABEL, "--json"],
        capture_output=True, text=True, timeout=60, check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or "t3 auth pairing create failed")
    credential = json.loads(result.stdout).get("credential")
    if not credential:
        raise RuntimeError("t3 auth pairing create returned no credential")
    return credential


def t3_is_up():
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{T3_PORT}/", timeout=3) as response:
            return response.status == 200
    except (urllib.error.URLError, OSError):
        return False


class Handler(BaseHTTPRequestHandler):
    server_version = "t3-code-launcher"

    def do_GET(self):
        if urllib.parse.urlsplit(self.path).path == "/healthz":
            if t3_is_up():
                self.respond(200, "T3 Code is running.")
            else:
                self.respond(503, f"T3 Code is not answering on port {T3_PORT}.")
            return

        # Coder's app proxy always adds X-Forwarded-For. A top-level browser
        # navigation cannot, so this rejects pages that reach the launcher
        # through DNS rebinding from a browser running inside the workspace.
        if not self.headers.get("X-Forwarded-For"):
            self.respond(403, "Open T3 Code from the Coder dashboard.")
            return

        target = server_host(self.headers.get("Host", ""))
        if target is None:
            self.respond(
                400,
                "T3 Code must be opened as a Coder subdomain app. Ask your Coder "
                "administrator to configure a wildcard access URL.",
            )
            return

        try:
            credential = mint_pairing_token()
        except Exception as error:  # noqa: BLE001 - report any failure to the user
            self.log_message("pairing failed: %s", error)
            self.respond(502, f"Could not create a T3 Code pairing token: {error}")
            return

        # A scheme-relative URL keeps the scheme the browser used for Coder.
        location = f"//{target}/pair#token={urllib.parse.quote(credential, safe='')}"
        self.send_response(302)
        self.send_header("Location", location)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def respond(self, status, message):
        body = (
            "<!doctype html><meta charset=utf-8><title>T3 Code</title>"
            f"<p>{html.escape(message)}</p>"
        ).encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        # The request line never carries the token, which is only sent in the
        # Location header.
        sys.stderr.write("%s %s\n" % (self.log_date_time_string(), fmt % args))


def main():
    server = ThreadingHTTPServer(("127.0.0.1", LISTEN_PORT), Handler)
    server.daemon_threads = True
    sys.stderr.write(f"T3 Code launcher listening on 127.0.0.1:{LISTEN_PORT}\n")
    server.serve_forever()


if __name__ == "__main__":
    main()
