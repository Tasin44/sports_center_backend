"""
Automated tests for authapp (Signup, OTP Verification, Resend Cooldown, Login,
Logout, Forgot/Reset Password, Policy Acceptance & Re-acceptance).
"""

import re
from datetime import timedelta

from django.core import mail
from django.test import override_settings
from django.urls import reverse
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from authapp.models import EmailOTP, PolicyDocument, PolicyDocumentTranslation, User


@override_settings(
    EMAIL_BACKEND="django.core.mail.backends.locmem.EmailBackend",
    REST_FRAMEWORK={
        "DEFAULT_AUTHENTICATION_CLASSES": (
            "rest_framework_simplejwt.authentication.JWTAuthentication",
        ),
        "DEFAULT_PERMISSION_CLASSES": (
            "rest_framework.permissions.IsAuthenticated",
        ),
        "EXCEPTION_HANDLER": "core.exceptions.custom_exception_handler",
        "DEFAULT_THROTTLE_CLASSES": [],
        "DEFAULT_THROTTLE_RATES": {
            "anon": "1000/hour",
            "user": "1000/hour",
            "auth_strict": "1000/hour",
            "otp_resend": "1000/hour",
        },
    },
)
class AuthFlowTests(APITestCase):
    def setUp(self):
        self.privacy = PolicyDocument.objects.create(
            doc_type=PolicyDocument.DocType.PRIVACY_POLICY,
            version="1.0",
            is_current=True,
            published_at=timezone.now(),
        )
        PolicyDocumentTranslation.objects.create(
            document=self.privacy, language="en", content_body="Privacy v1"
        )
        self.terms = PolicyDocument.objects.create(
            doc_type=PolicyDocument.DocType.TERMS_OF_SERVICE,
            version="1.0",
            is_current=True,
            published_at=timezone.now(),
        )
        PolicyDocumentTranslation.objects.create(
            document=self.terms, language="en", content_body="Terms v1"
        )

    def _extract_last_otp(self) -> str:
        body = mail.outbox[-1].body
        match = re.search(r"\b(\d{6})\b", body)
        self.assertIsNotNone(match, f"No 6-digit OTP found in email: {body}")
        return match.group(1)

    def _signup_payload(self, email="alex@example.com"):
        return {
            "full_name": "Alex Federer",
            "date_of_birth": "1995-05-15",
            "gender": "male",
            "phone": "+41791234567",
            "email": email,
            "password": "StrongPassword123!",
            "confirm_password": "StrongPassword123!",
            "language": "en",
            "accept_privacy_policy": True,
            "accept_terms_of_service": True,
        }

    def test_signup_requires_policy_acceptance(self):
        payload = self._signup_payload()
        payload["accept_privacy_policy"] = False
        res = self.client.post(reverse("authapp:signup"), payload, format="json")
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(res.data["success"])
        self.assertEqual(res.data["statusCode"], 400)
        self.assertIn("timestamp", res.data)

    def test_full_signup_otp_login_logout_flow(self):
        # 1. Signup
        res = self.client.post(reverse("authapp:signup"), self._signup_payload(), format="json")
        self.assertEqual(res.status_code, status.HTTP_201_CREATED)
        self.assertTrue(res.data["success"])
        self.assertEqual(len(mail.outbox), 1)
        otp_code = self._extract_last_otp()

        # Verify OTP is hashed in DB (never raw)
        otp_record = EmailOTP.objects.first()
        self.assertNotEqual(otp_record.code_hash, otp_code)

        # 2. Login BEFORE OTP verification must be blocked
        login_res = self.client.post(
            reverse("authapp:login"),
            {"email": "alex@example.com", "password": "StrongPassword123!"},
            format="json",
        )
        self.assertEqual(login_res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertFalse(login_res.data["success"])
        self.assertEqual(login_res.data["statusCode"], 403)
        self.assertIn("timestamp", login_res.data)

        # 3. Wrong OTP fails and increments attempts
        bad_otp = self.client.post(
            reverse("authapp:verify-otp"),
            {"email": "alex@example.com", "otp": "000000" if otp_code != "000000" else "999999"},
            format="json",
        )
        self.assertEqual(bad_otp.status_code, status.HTTP_400_BAD_REQUEST)
        otp_record.refresh_from_db()
        self.assertEqual(otp_record.attempts, 1)

        # 4. Correct OTP verifies email
        verify_res = self.client.post(
            reverse("authapp:verify-otp"),
            {"email": "alex@example.com", "otp": otp_code},
            format="json",
        )
        self.assertEqual(verify_res.status_code, status.HTTP_200_OK)
        self.assertTrue(verify_res.data["data"]["user"]["is_email_verified"])

        # 5. Login succeeds and returns JWT pair
        login_ok = self.client.post(
            reverse("authapp:login"),
            {"email": "alex@example.com", "password": "StrongPassword123!"},
            format="json",
        )
        self.assertEqual(login_ok.status_code, status.HTTP_200_OK)
        self.assertFalse(login_ok.data["data"]["requires_policy_acceptance"])
        access = login_ok.data["data"]["tokens"]["access"]
        refresh = login_ok.data["data"]["tokens"]["refresh"]

        # 6. Logout blacklists refresh token
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {access}")
        logout_res = self.client.post(
            reverse("authapp:logout"), {"refresh": refresh}, format="json"
        )
        self.assertEqual(logout_res.status_code, status.HTTP_200_OK)

        # Reusing blacklisted refresh token fails
        refresh_res = self.client.post(
            reverse("authapp:token-refresh"), {"refresh": refresh}, format="json"
        )
        self.assertEqual(refresh_res.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_otp_resend_cooldown_enforced(self):
        self.client.post(reverse("authapp:signup"), self._signup_payload(), format="json")
        # Immediate resend should hit 2-minute cooldown
        res = self.client.post(
            reverse("authapp:resend-otp"), {"email": "alex@example.com"}, format="json"
        )
        self.assertEqual(res.status_code, status.HTTP_429_TOO_MANY_REQUESTS)

        # Backdate OTP by 3 minutes -> resend succeeds
        EmailOTP.objects.update(created_at=timezone.now() - timedelta(minutes=3))
        res_ok = self.client.post(
            reverse("authapp:resend-otp"), {"email": "alex@example.com"}, format="json"
        )
        self.assertEqual(res_ok.status_code, status.HTTP_200_OK)
        self.assertEqual(len(mail.outbox), 2)

    def test_forgot_and_reset_password_flow(self):
        user = User.objects.create_user(
            email="reset@example.com",
            password="OldPassword123!",
            full_name="Reset User",
            language="en",
            email_verified_at=timezone.now(),
        )
        # Non-existent email returns same 200 (no enumeration)
        res_unknown = self.client.post(
            reverse("authapp:forgot-password"),
            {"email": "nobody@example.com"},
            format="json",
        )
        self.assertEqual(res_unknown.status_code, status.HTTP_200_OK)
        self.assertEqual(len(mail.outbox), 0)

        # Real email dispatches reset OTP
        res_forgot = self.client.post(
            reverse("authapp:forgot-password"),
            {"email": user.email},
            format="json",
        )
        self.assertEqual(res_forgot.status_code, status.HTTP_200_OK)
        self.assertEqual(len(mail.outbox), 1)
        code = self._extract_last_otp()

        # Reset password
        res_reset = self.client.post(
            reverse("authapp:reset-password"),
            {
                "email": user.email,
                "otp": code,
                "new_password": "NewStrongPassword456!",
                "confirm_password": "NewStrongPassword456!",
            },
            format="json",
        )
        self.assertEqual(res_reset.status_code, status.HTTP_200_OK)

        # Login with new password works
        login_res = self.client.post(
            reverse("authapp:login"),
            {"email": user.email, "password": "NewStrongPassword456!"},
            format="json",
        )
        self.assertEqual(login_res.status_code, status.HTTP_200_OK)

    def test_new_policy_version_triggers_reaccept_flag_on_login(self):
        self.client.post(reverse("authapp:signup"), self._signup_payload(), format="json")
        code = self._extract_last_otp()
        self.client.post(
            reverse("authapp:verify-otp"),
            {"email": "alex@example.com", "otp": code},
            format="json",
        )

        # Admin publishes Privacy Policy v2.0
        self.privacy.is_current = False
        self.privacy.save()
        v2 = PolicyDocument.objects.create(
            doc_type=PolicyDocument.DocType.PRIVACY_POLICY,
            version="2.0",
            is_current=True,
            published_at=timezone.now(),
        )

        login_res = self.client.post(
            reverse("authapp:login"),
            {"email": "alex@example.com", "password": "StrongPassword123!"},
            format="json",
        )
        self.assertEqual(login_res.status_code, status.HTTP_200_OK)
        self.assertTrue(login_res.data["data"]["requires_policy_acceptance"])
        self.assertEqual(login_res.data["data"]["pending_policies"][0]["version"], "2.0")

        # User accepts v2.0
        access = login_res.data["data"]["tokens"]["access"]
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {access}")
        accept_res = self.client.post(
            reverse("authapp:policies-accept"),
            {"policy_document_ids": [v2.id]},
            format="json",
        )
        self.assertEqual(accept_res.status_code, status.HTTP_200_OK)

        # Next login requires no re-acceptance
        login_res2 = self.client.post(
            reverse("authapp:login"),
            {"email": "alex@example.com", "password": "StrongPassword123!"},
            format="json",
        )
        self.assertFalse(login_res2.data["data"]["requires_policy_acceptance"])
