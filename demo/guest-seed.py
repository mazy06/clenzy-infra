"""Enregistre les données chiffrées de démonstration via le PMS."""
from http import HTTPStatus
import json
import sys
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request

import launcher

SERVER = "http://pms-server:8080/api"


def demo_headers(request, token_provider, profile_only):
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
        raise ValueError("Le peuplement exige l’organisation de démonstration isolée")
    return headers


def populate(request=launcher.request_json, token_provider=launcher.demo_token, profile_only=False):
    headers = demo_headers(request, token_provider, profile_only)
    if profile_only:
        return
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


def populate_welcome_instructions(request=launcher.request_json, token_provider=launcher.demo_token):
    headers = demo_headers(request, token_provider, profile_only=False)
    catalog = json.loads(Path(__file__).with_name("catalog.json").read_text())
    guides = json.loads(Path(__file__).with_name("welcome-guides.json").read_text())
    names = {home["handle"]: home["name"] for home in catalog}
    page = request(Request(SERVER + "/properties?size=50", headers=headers))
    properties = {home["name"]: home["id"] for home in page["content"] if home["name"] in names.values()}
    if len(properties) != 12 or len(guides) != 12 or {guide["handle"] for guide in guides} != set(names):
        raise ValueError("Les douze logements et notices d’arrivée sont requis")

    created = 0
    for guide in guides:
        property_id = properties[names[guide["handle"]]]
        url = f"{SERVER}/properties/{property_id}/check-in-instructions"
        try:
            request(Request(url, headers=headers))
            continue
        except HTTPError as error:
            if error.code != HTTPStatus.NOT_FOUND:
                raise
        fields = {
            "accessCode": f'DEMO-{guide["handle"].upper()}',
            "wifiName": guide["wifiName"],
            "wifiPassword": f'Demo-{guide["handle"].capitalize()}-Invite',
            "arrivalInstructions": guide["arrival"],
            "departureInstructions": guide["departure"],
            "parkingInfo": guide["parking"],
            "houseRules": guide["rules"],
            "additionalNotes": "Adresse du logement, réseau Wi-Fi et code d’accès fictifs. "
                               "Les bonnes adresses du livret sont des lieux réels.",
        }
        request(Request(url, headers=headers, data=json.dumps(fields).encode(), method="PUT"))
        created += 1
    print(f"Consignes d’arrivée créées : {created}/{len(guides)}")


if __name__ == "__main__":
    try:
        if sys.argv[1:] == ["--welcome-guides"]:
            populate_welcome_instructions()
        else:
            populate(profile_only=sys.argv[1:] == ["--profile-only"])
    except (OSError, ValueError, TypeError, KeyError):
        raise SystemExit("Impossible de provisionner les données fictives dans le PMS de démonstration")
