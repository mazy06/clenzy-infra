"""Génère le realm dédié dans le répertoire privé du VPS de démonstration."""
import json
import os
from pathlib import Path

from launcher import SUBJECT

site = os.environ.get("DEMO_APP_ORIGIN") or "https://" + os.environ["DEMO_APP_HOST"]
audience = {
    "name": "baitly-demo-backend",
    "protocol": "openid-connect",
    "protocolMapper": "oidc-audience-mapper",
    "config": {"included.client.audience": "clenzy-api", "access.token.claim": "true"},
}
realm = {
    "realm": "baitly-demo",
    "enabled": True,
    "sslRequired": "external",
    "registrationAllowed": False,
    "loginWithEmailAllowed": True,
    "bruteForceProtected": True,
    "accessTokenLifespan": 900,
    "ssoSessionIdleTimeout": 900,
    "ssoSessionMaxLifespan": 900,
    "roles": {"realm": [{"name": "HOST"}]},
    "clients": [
        {
            "clientId": "clenzy-api", "enabled": True, "protocol": "openid-connect",
            "publicClient": False, "standardFlowEnabled": False,
            "directAccessGrantsEnabled": False, "secret": os.environ["DEMO_BACKEND_CLIENT_SECRET"],
        },
        {
            "clientId": "clenzy-web", "enabled": True, "protocol": "openid-connect", "publicClient": True,
            "redirectUris": [site + "/*"], "webOrigins": [site],
            "standardFlowEnabled": True, "directAccessGrantsEnabled": False,
            "attributes": {"pkce.code.challenge.method": "S256"},
            "protocolMappers": [audience],
        },
        {
            "clientId": "baitly-isolated-demo-launcher", "enabled": True, "protocol": "openid-connect",
            "publicClient": False, "standardFlowEnabled": False,
            "directAccessGrantsEnabled": True, "secret": os.environ["DEMO_LAUNCHER_SECRET"],
            "protocolMappers": [audience],
        },
    ],
    "users": [{
        "id": SUBJECT, "username": "visiteur-demo", "email": "visiteur@example.invalid",
        "firstName": "Visiteur", "lastName": "Démo", "enabled": True, "emailVerified": True,
        "realmRoles": ["HOST"],
        "credentials": [{"type": "password", "value": os.environ["DEMO_GUEST_PASSWORD"], "temporary": False}],
    }],
}
Path("demo-runtime/realm.json").write_text(json.dumps(realm))
