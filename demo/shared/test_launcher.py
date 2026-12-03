"""Tests de la création de session du portail, avec fournisseur simulé localement."""
import os
import unittest
from unittest.mock import patch

from launcher import session_cookie


class LauncherTest(unittest.TestCase):
    def setUp(self):
        self.subject = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        configuration = patch.dict(os.environ, {
            "DEMO_GUEST_PASSWORD": "fake-secret",
            "DEMO_LAUNCHER_SECRET": "fake-secret",
            "DEMO_GATEWAY_SECRET": "a" * 64,
            "DEMO_SUBJECT": self.subject,
            "DEMO_ORGANIZATION_ID": "15",
        })
        configuration.start()
        self.addCleanup(configuration.stop)
        self.user = {"authenticated": True, "subject": self.subject,
                     "organizationId": 15, "role": "HOST", "email": "portfolio-demo@example.invalid"}

    def fetch(self, req):
        if req.get_method() == "POST":
            self.assertTrue(req.full_url.endswith("/token"))
            return {"access_token": "header.payload.signature", "expires_in": 900}
        self.assertEqual(req.full_url, "http://clenzy-server:8080/api/me")
        self.assertEqual(req.get_header("Authorization"), "Bearer header.payload.signature")
        self.assertEqual(req.get_header("X-baitly-portfolio-gateway"), "a" * 64)
        return self.user

    def test_cookie_is_partitioned_and_short_lived(self):
        self.assertEqual(session_cookie(self.fetch),
                         "clenzy_auth=header.payload.signature; Max-Age=900; Path=/; Secure; HttpOnly; SameSite=None; Partitioned")

    def test_no_cookie_for_another_tenant_or_staff(self):
        for changed in ({"organizationId": 16}, {"role": "SUPER_ADMIN"}, {"subject": "another-user"}):
            with self.subTest(changed=changed):
                original = self.user.copy()
                self.user.update(changed)
                with self.assertRaises(ValueError):
                    session_cookie(self.fetch)
                self.user = original
