"""Ouvre une session hôte limitée dans le realm Baitly de démonstration."""
import json
import os
import re
from collections import defaultdict, deque
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Lock
from time import monotonic
from urllib.parse import urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

SUBJECT = "37d947e2-1559-4cca-94f8-335da67528ce"
KEYCLOAK = "http://keycloak:8080/realms/baitly-demo/protocol/openid-connect/token"
SESSION = "http://pms-server:8080/api/auth/session"
attempts = defaultdict(deque)
attempt_lock = Lock()
JWT = re.compile(r"[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+")


def origin(url):
    parts = urlsplit(url)
    return f"{parts.scheme}://{parts.netloc}"


def allowed_attempt(address, now):
    with attempt_lock:
        recent = attempts[address]
        while recent and recent[0] <= now - 60:
            recent.popleft()
        if len(recent) >= 12:
            return False
        recent.append(now)
        if len(attempts) > 1024:
            for ip, history in list(attempts.items()):
                if history[-1] <= now - 60:
                    del attempts[ip]
            if len(attempts) > 1024:
                attempts.pop(address, None)
                return False
        return True


class RejectRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


http = build_opener(RejectRedirect())


def request_json(request):
    with http.open(request, timeout=8) as response:
        return json.load(response)


def demo_token(request=request_json):
    tokens = request(Request(KEYCLOAK, data=urlencode({
        "grant_type": "password",
        "client_id": "baitly-isolated-demo-launcher",
        "client_secret": os.environ["DEMO_LAUNCHER_SECRET"],
        "username": "visiteur-demo",
        "password": os.environ["DEMO_GUEST_PASSWORD"],
    }).encode(), headers={"Content-Type": "application/x-www-form-urlencoded"}))
    token = tokens.get("access_token", "")
    if not JWT.fullmatch(token):
        raise ValueError("Jeton de démonstration invalide")
    session = request(Request(SESSION, headers={"Authorization": f"Bearer {token}"}))
    roles = session.get("roles", [])
    if (session.get("authenticated") is not True or session.get("subject") != SUBJECT
            or "HOST" not in roles
            or any(role.startswith(("SUPER_", "PLATFORM_")) or role == "ADMIN" for role in roles)):
        raise ValueError("Identité de démonstration inattendue")
    ttl = min(int(tokens["expires_in"]), 900)
    if ttl <= 0:
        raise ValueError("Session expirée")
    return token, ttl


def demo_session():
    token, ttl = demo_token()
    return f"clenzy_auth={token}; Max-Age={ttl}; Path=/; Secure; HttpOnly; SameSite=None; Partitioned"


class Launcher(BaseHTTPRequestHandler):
    def log_message(self, *_):
        # Aucun identifiant de session ni contenu d’authentification dans les journaux.
        return

    def do_GET(self):
        if self.path != "/demo/launch":
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        if origin(self.headers.get("Referer", "")) != os.environ["DEMO_PORTFOLIO_ORIGIN"]:
            self.send_error(HTTPStatus.FORBIDDEN)
            return
        if not allowed_attempt(self.headers.get("X-Real-IP") or self.client_address[0], monotonic()):
            self.send_error(HTTPStatus.TOO_MANY_REQUESTS)
            return
        try:
            cookie = demo_session()
        except (OSError, ValueError, KeyError, TypeError):
            self.send_error(HTTPStatus.SERVICE_UNAVAILABLE, "Session de demonstration indisponible")
            return
        self.send_response(HTTPStatus.SEE_OTHER)
        self.send_header("Location", "/planning")
        self.send_header("Set-Cookie", cookie)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), Launcher).serve_forever()
