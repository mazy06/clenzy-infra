"""Ouvre une session courte pour l'identité fictive, après validation par le PMS."""
import ipaddress
import json
import os
import re
from collections import defaultdict, deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Lock
from time import monotonic
from urllib.parse import urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

KEYCLOAK = "http://clenzy-keycloak:8080/realms/clenzy/protocol/openid-connect/token"
ME = "http://clenzy-server:8080/api/me"
JWT = re.compile(r"[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+")
attempts = defaultdict(deque)
global_attempts = deque()
attempt_lock = Lock()


class RejectRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


http = build_opener(RejectRedirect())


def request_json(request):
    with http.open(request, timeout=6) as response:
        return json.load(response)


def allowed_attempt(address, now):
    with attempt_lock:
        while global_attempts and global_attempts[0] <= now - 60:
            global_attempts.popleft()
        if len(global_attempts) >= 60:
            return False
        for ip, history in list(attempts.items()):
            if history[-1] <= now - 60:
                del attempts[ip]
        recent = attempts[address]
        if len(recent) >= 6:
            return False
        recent.append(now)
        global_attempts.append(now)
        return True


def session_cookie(request=request_json):
    tokens = request(Request(KEYCLOAK, data=urlencode({
        "grant_type": "password",
        "client_id": "baitly-demo-launcher",
        "client_secret": os.environ["DEMO_LAUNCHER_SECRET"],
        "username": "portfolio-demo@example.invalid",
        "password": os.environ["DEMO_GUEST_PASSWORD"],
    }).encode(), headers={"Content-Type": "application/x-www-form-urlencoded"}))
    token = tokens.get("access_token", "")
    if not JWT.fullmatch(token):
        raise ValueError("Format JWT invalide")
    user = request(Request(ME, headers={
        "Authorization": f"Bearer {token}",
        "X-Baitly-Portfolio-Gateway": os.environ["DEMO_GATEWAY_SECRET"],
    }))
    if (user.get("authenticated") is not True
            or user.get("subject") != os.environ["DEMO_SUBJECT"]
            or user.get("organizationId") != int(os.environ["DEMO_ORGANIZATION_ID"])
            or user.get("role") != "HOST"
            or user.get("email") != "portfolio-demo@example.invalid"):
        raise ValueError("Identité de démonstration inattendue")
    ttl = int(tokens["expires_in"])
    if not 0 < ttl <= 900:
        raise ValueError("Durée de session invalide")
    return f"clenzy_auth={token}; Max-Age={ttl}; Path=/; Secure; HttpOnly; SameSite=None; Partitioned"


class Launcher(BaseHTTPRequestHandler):
    def log_message(self, *_):
        # Les identifiants de session restent hors des journaux.
        return

    def do_GET(self):
        if self.path != "/demo/launch":
            self.send_error(404)
            return
        try:
            referer = urlsplit(self.headers.get("Referer", ""))
            address = str(ipaddress.ip_address(self.headers.get("X-Baitly-Visitor-IP", "")))
        except ValueError:
            self.send_error(403)
            return
        if (f"{referer.scheme}://{referer.netloc}" != os.environ["DEMO_PORTFOLIO_ORIGIN"]
                or self.headers.get("Sec-Fetch-Dest") != "iframe"):
            self.send_error(403)
            return
        if not allowed_attempt(address, monotonic()):
            self.send_error(429)
            return
        try:
            cookie = session_cookie()
        except (OSError, ValueError, KeyError, TypeError):
            self.send_error(503, "Session de demonstration indisponible")
            return
        self.send_response(303)
        self.send_header("Location", "/planning")
        self.send_header("Set-Cookie", cookie)
        self.send_header("Cache-Control", "private, no-store")
        self.end_headers()


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), Launcher).serve_forever()
