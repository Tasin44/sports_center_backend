"""
Automated tests for profileapp (Sports Questionnaire, Profile Setup, Profile Edit,
Initial Provisional Level Calculation, Settings, Player Search, User Blocking).
"""

from decimal import Decimal
from django.core.management import call_command
from django.test import override_settings
from django.urls import reverse
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from authapp.models import User
from profileapp.models import Sport, SportQuestion


@override_settings(
    REST_FRAMEWORK={
        "DEFAULT_AUTHENTICATION_CLASSES": (
            "rest_framework_simplejwt.authentication.JWTAuthentication",
        ),
        "DEFAULT_PERMISSION_CLASSES": (
            "rest_framework.permissions.IsAuthenticated",
        ),
        "EXCEPTION_HANDLER": "core.exceptions.custom_exception_handler",
        "DEFAULT_THROTTLE_CLASSES": [],
    }
)
class ProfileFlowTests(APITestCase):
    def setUp(self):
        call_command("seed_initial_data")
        self.user = User.objects.create_user(
            email="player1@example.com",
            password="StrongPassword123!",
            full_name="Player One",
            username="player1",
            language="en",
            email_verified_at=timezone.now(),
        )
        self.other_user = User.objects.create_user(
            email="player2@example.com",
            password="StrongPassword123!",
            full_name="Player Two",
            username="player2",
            language="fr",
            email_verified_at=timezone.now(),
        )
        self.client.force_authenticate(user=self.user)

    def test_sports_questionnaire_endpoint(self):
        res = self.client.get(reverse("profileapp:sports-questionnaire"))
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual(len(res.data["data"]["sports"]), 4)
        self.assertEqual(len(res.data["data"]["sports"][0]["questions"]), 12)

    def test_profile_setup_computes_provisional_level_and_updates_profile(self):
        padel = Sport.objects.get(code="padel")
        q1 = SportQuestion.objects.get(sport=padel, code="years_playing")
        q2 = SportQuestion.objects.get(sport=padel, code="self_rating")
        opt1 = q1.options.get(text_key="opt.years.3_5")      # 6.00
        opt2 = q2.options.get(text_key="opt.self.intermediate")  # 4.00

        setup_res = self.client.post(
            reverse("profileapp:profile-setup"),
            {
                "location_label": "Lausanne, Vaud",
                "latitude": "46.519653",
                "longitude": "6.632273",
                "main_goal": "improve",
                "sport_codes": ["padel", "tennis"],
                "answers": [
                    {"question_id": q1.id, "option_id": opt1.id},
                    {"question_id": q2.id, "option_id": opt2.id},
                ],
            },
            format="json",
        )
        self.assertEqual(setup_res.status_code, status.HTTP_200_OK)
        sports_data = {s["sport_code"]: s for s in setup_res.data["data"]["sports"]}
        self.assertEqual(Decimal(sports_data["padel"]["level"]), Decimal("5.000000"))
        self.assertTrue(sports_data["padel"]["is_provisional"])
        self.assertTrue(setup_res.data["data"]["profile"]["is_new_player"])

        # PATCH /profile/me/ updates name & language (email stays immutable)
        patch_res = self.client.patch(
            reverse("profileapp:my-profile"),
            {
                "full_name": "Player One Updated",
                "language": "fr",
                "email": "hacked@example.com",
            },
            format="multipart",
        )
        self.assertEqual(patch_res.status_code, status.HTTP_200_OK)
        self.user.refresh_from_db()
        self.assertEqual(self.user.full_name, "Player One Updated")
        self.assertEqual(self.user.language, "fr")
        self.assertEqual(self.user.email, "player1@example.com")

    def test_settings_update_persists_privacy_and_biometric_flags(self):
        res = self.client.patch(
            reverse("profileapp:user-settings"),
            {
                "auto_level_post_enabled": False,
                "biometric_enabled": True,
                "search_radius_km": 35,
                "language": "de",
            },
            format="json",
        )
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertFalse(res.data["data"]["auto_level_post_enabled"])
        self.assertTrue(res.data["data"]["biometric_enabled"])
        self.assertEqual(res.data["data"]["language"], "de")

    def test_player_search_and_block_hides_blocked_user(self):
        # Before block: other_user appears in search & public profile
        search_res = self.client.get(reverse("profileapp:player-search"), {"q": "Player Two"})
        self.assertEqual(search_res.status_code, status.HTTP_200_OK)
        self.assertEqual(len(search_res.data["data"]["players"]), 1)

        # Block other_user
        block_res = self.client.post(
            reverse("profileapp:block-list-create"),
            {"target_public_id": str(self.other_user.public_id)},
            format="json",
        )
        self.assertEqual(block_res.status_code, status.HTTP_201_CREATED)

        # After block: hidden from search and public profile
        search_after = self.client.get(reverse("profileapp:player-search"), {"q": "Player Two"})
        self.assertEqual(len(search_after.data["data"]["players"]), 0)

        pub_res = self.client.get(
            reverse("profileapp:public-profile", kwargs={"public_id": self.other_user.public_id})
        )
        self.assertEqual(pub_res.status_code, status.HTTP_404_NOT_FOUND)

        # Unblock restores visibility
        unblock_res = self.client.delete(
            reverse("profileapp:unblock-user", kwargs={"public_id": self.other_user.public_id})
        )
        self.assertEqual(unblock_res.status_code, status.HTTP_200_OK)
        search_restored = self.client.get(reverse("profileapp:player-search"), {"q": "Player Two"})
        self.assertEqual(len(search_restored.data["data"]["players"]), 1)
