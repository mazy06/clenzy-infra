"""Crée des profils fictifs via le PMS pour utiliser son chiffrement des voyageurs."""
import json
from urllib.request import Request

import launcher

SERVER = "http://pms-server:8080/api"


def populate(request=launcher.request_json, token_provider=launcher.demo_token):
    token, _ = token_provider()
    headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
    user = request(Request(SERVER + "/me", headers=headers))
    if (user.get("subject") != launcher.SUBJECT or user.get("email") != "visiteur@example.invalid"
            or user.get("organizationName") != "Baitly Démonstration"
            or user.get("role") != "HOST"):
        raise ValueError("Le peuplement des voyageurs exige l’organisation de démonstration isolée")

    for first_name, email_prefix in (("Camille", "camille"), ("Lou", "lou")):
        fields = {
            "firstName": first_name,
            "lastName": "Démo",
            "email": f"{email_prefix}@example.invalid",
            "language": "fr",
            "countryCode": "FR",
        }
        request(Request(SERVER + "/guests", headers=headers, data=json.dumps(fields).encode()))


if __name__ == "__main__":
    try:
        populate()
    except (OSError, ValueError, TypeError, KeyError):
        raise SystemExit("Impossible de créer les voyageurs dans le PMS de démonstration")
