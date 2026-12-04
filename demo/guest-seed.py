"""Crée des profils fictifs via le PMS pour utiliser son chiffrement des voyageurs."""
import json
import sys
from pathlib import Path
from urllib.request import Request

import launcher

SERVER = "http://pms-server:8080/api"


def populate(request=launcher.request_json, token_provider=launcher.demo_token, profile_only=False):
    token, _ = token_provider()
    headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
    user = request(Request(SERVER + "/me", headers=headers))
    if (user.get("subject") != launcher.SUBJECT or user.get("email") != "visiteur@example.invalid"
            or user.get("role") != "HOST" or not user.get("id")):
        raise ValueError("L’identité fictive n’a pas été provisionnée par le PMS")
    organization = user.get("organizationName")
    if profile_only and (organization is None or organization == "Baitly Démonstration"):
        return
    if organization != "Baitly Démonstration":
        raise ValueError("Le peuplement des voyageurs exige l’organisation de démonstration isolée")

    catalog = json.loads(Path(__file__).with_name("catalog.json").read_text())
    for item in catalog:
        fields = {
            "firstName": item["first_name"],
            "lastName": "Démo",
            "email": f'{item["handle"]}@example.invalid',
            "language": "fr",
            "countryCode": "FR",
            "notes": f'Fiche fictive de démo · {item["handle"]}',
        }
        request(Request(SERVER + "/guests", headers=headers, data=json.dumps(fields).encode()))


if __name__ == "__main__":
    try:
        populate(profile_only=sys.argv[1:] == ["--profile-only"])
    except (OSError, ValueError, TypeError, KeyError):
        raise SystemExit("Impossible de provisionner les comptes fictifs dans le PMS de démonstration")
