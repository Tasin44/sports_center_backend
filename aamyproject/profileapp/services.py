"""
profileapp Services (SRP + OCP Strategy + DIP + DI + Transaction Management).
"""

import logging
from collections import defaultdict
from decimal import Decimal, ROUND_HALF_UP
from typing import Any, Sequence

from django.db import transaction
from django.utils import timezone

from authapp.interfaces import UserRepositoryProtocol
from authapp.models import User
from authapp.repositories import DjangoUserRepository
from core.exceptions import (
    ConflictDomainError,
    NotFoundDomainError,
    ValidationDomainError,
)
from profileapp.interfaces import (
    BlockRepositoryProtocol,
    InitialLevelStrategyProtocol,
    ProfileRepositoryProtocol,
    SettingsRepositoryProtocol,
    SportRepositoryProtocol,
)
from profileapp.models import QuestionOption, Sport, UserBlock, UserProfile, UserSettings
from profileapp.repositories import (
    DjangoBlockRepository,
    DjangoProfileRepository,
    DjangoSettingsRepository,
    DjangoSportRepository,
)

logger = logging.getLogger(__name__)


class WeightedAverageLevelStrategy:
    """
    Default InitialLevelStrategyProtocol (OCP — easily swappable when client finalizes weights).
    Maps the average of answered options' score_value (1.00–10.00) clamped to [1.00, 10.00].
    """

    DEFAULT_LEVEL = Decimal("2.000000")
    MIN_LEVEL = Decimal("1.000000")
    MAX_LEVEL = Decimal("10.000000")

    def calculate(self, options: Sequence[QuestionOption]) -> Decimal:
        scored = [opt.score_value for opt in options if opt.score_value > Decimal("0")]
        if not scored:
            return self.DEFAULT_LEVEL
        avg = sum(scored) / Decimal(len(scored))
        clamped = max(self.MIN_LEVEL, min(self.MAX_LEVEL, avg))
        return clamped.quantize(Decimal("0.000001"), rounding=ROUND_HALF_UP)


class ProfileService:
    """Single Responsibility: Profile setup, editing, public view, and player search."""

    def __init__(
        self,
        profile_repo: ProfileRepositoryProtocol,
        sport_repo: SportRepositoryProtocol,
        settings_repo: SettingsRepositoryProtocol,
        block_repo: BlockRepositoryProtocol,
        user_repo: UserRepositoryProtocol,
        level_strategy: InitialLevelStrategyProtocol,
    ):
        self.profile_repo = profile_repo
        self.sport_repo = sport_repo
        self.settings_repo = settings_repo
        self.block_repo = block_repo
        self.user_repo = user_repo
        self.level_strategy = level_strategy

    def list_sports_with_questions(self) -> Sequence[Sport]:
        return self.sport_repo.get_active_sports_with_questions()

    def _validate_and_group_options(
        self,
        *,
        selected_sports: Sequence[Sport],
        answers: Sequence[dict[str, int]],
    ) -> tuple[list[tuple[int, int]], dict[int, list[QuestionOption]]]:
        if not answers:
            return [], {}

        sport_ids = {s.id for s in selected_sports}
        option_ids = [item["option_id"] for item in answers]
        options = self.sport_repo.get_options_by_ids(option_ids)
        options_by_id = {opt.id: opt for opt in options}

        pairs: list[tuple[int, int]] = []
        options_by_sport: dict[int, list[QuestionOption]] = defaultdict(list)

        for item in answers:
            opt = options_by_id.get(item["option_id"])
            if opt is None or opt.question_id != item["question_id"]:
                raise ValidationDomainError(
                    message_key="profile.questions.invalid",
                    code="INVALID_QUESTIONNAIRE_ANSWER",
                )
            if opt.question.sport_id not in sport_ids:
                raise ValidationDomainError(
                    message_key="profile.questions.invalid",
                    code="ANSWER_SPORT_MISMATCH",
                )
            pairs.append((opt.question_id, opt.id))
            options_by_sport[opt.question.sport_id].append(opt)

        return pairs, options_by_sport

    def setup_profile(
        self,
        *,
        user: User,
        # location_label: str,
        # latitude: Decimal,
        # longitude: Decimal,
        # map_place_id: str | None = None,
        # main_goal: str | None = None,
        sport_codes: Sequence[str],
        answers: Sequence[dict[str, int]] = (),
    ) -> dict[str, Any]:
        if not sport_codes:
            raise ValidationDomainError(
                message_key="profile.sports.required", code="SPORTS_REQUIRED"
            )

        unique_codes = list(dict.fromkeys(c.strip().lower() for c in sport_codes))
        sports = list(self.sport_repo.get_active_by_codes(unique_codes))
        if len(sports) != len(unique_codes):
            raise ValidationDomainError(
                message_key="profile.sports.invalid", code="INVALID_SPORTS"
            )

        pairs, options_by_sport = self._validate_and_group_options(
            selected_sports=sports, answers=answers
        )

        with transaction.atomic():
            profile = self.profile_repo.get_or_create_profile(user)
            # profile.location_label = location_label.strip()
            # profile.map_place_id = map_place_id
            # profile.latitude = latitude
            # profile.longitude = longitude
            # if main_goal:
            #     profile.main_goal = main_goal
            if profile.profile_completed_at is None:
                profile.profile_completed_at = timezone.now()
            self.profile_repo.save_profile(profile)

            # Ensure default user_settings row exists
            self.settings_repo.get_or_create_settings(user)

            if pairs:
                self.profile_repo.upsert_answers(user=user, question_option_pairs=pairs)

            user_sports = []
            for sport in sports:
                initial_level = self.level_strategy.calculate(options_by_sport.get(sport.id, []))
                us = self.profile_repo.upsert_user_sport(
                    user=user, sport=sport, initial_level=initial_level
                )
                user_sports.append(us)

        logger.info("Profile setup completed user_id=%s sports=%s", user.id, unique_codes)
        return {
            "user": user,
            "profile": profile,
            "sports": self.profile_repo.get_user_sports(user),
            "settings": self.settings_repo.get_or_create_settings(user),
        }

    def get_my_profile(self, *, user: User) -> dict[str, Any]:
        profile = self.profile_repo.get_or_create_profile(user)
        user_settings = self.settings_repo.get_or_create_settings(user)
        user_sports = self.profile_repo.get_user_sports(user)
        return {
            "user": user,
            "profile": profile,
            "sports": user_sports,
            "settings": user_settings,
        }

    def update_profile(self, *, user: User, payload: dict[str, Any]) -> dict[str, Any]:
        # Note: email is intentionally immutable per spec (details.txt line 1444)
        user_fields_to_update: list[str] = []

        if "username" in payload and payload["username"]:
            new_username = payload["username"].strip()
            if new_username.lower() != (user.username or "").lower():
                if self.user_repo.exists_by_username(new_username):
                    raise ConflictDomainError(
                        message_key="auth.username.already_exists",
                        code="USERNAME_ALREADY_EXISTS",
                    )
                user.username = new_username
                user_fields_to_update.append("username")

        for field in ("full_name", "date_of_birth", "gender", "profile_image", "profile_image_url", "language"):
            if field in payload:
                val = payload[field]
                if isinstance(val, str):
                    val = val.strip()
                setattr(user, field, val)
                user_fields_to_update.append(field)

        sport_codes = payload.get("sport_codes")
        answers = payload.get("answers") or []
        sports: list[Sport] = []
        pairs: list[tuple[int, int]] = []
        options_by_sport: dict[int, list[QuestionOption]] = {}

        if sport_codes is not None:
            if not sport_codes:
                raise ValidationDomainError(
                    message_key="profile.sports.required", code="SPORTS_REQUIRED"
                )
            unique_codes = list(dict.fromkeys(c.strip().lower() for c in sport_codes))
            sports = list(self.sport_repo.get_active_by_codes(unique_codes))
            if len(sports) != len(unique_codes):
                raise ValidationDomainError(
                    message_key="profile.sports.invalid", code="INVALID_SPORTS"
                )
            pairs, options_by_sport = self._validate_and_group_options(
                selected_sports=sports, answers=answers
            )
        elif answers:
            existing_sports = [us.sport for us in self.profile_repo.get_user_sports(user)]
            pairs, options_by_sport = self._validate_and_group_options(
                selected_sports=existing_sports, answers=answers
            )
            sports = existing_sports

        with transaction.atomic():
            if user_fields_to_update:
                self.user_repo.save(user, update_fields=user_fields_to_update)

            profile = self.profile_repo.get_or_create_profile(user)
            profile_changed = False
            for field in ("location_label", "map_place_id", "latitude", "longitude", "main_goal"):
                if field in payload:
                    setattr(profile, field, payload[field])
                    profile_changed = True
            if profile_changed:
                self.profile_repo.save_profile(profile)

            if pairs:
                self.profile_repo.upsert_answers(user=user, question_option_pairs=pairs)

            if sports:
                for sport in sports:
                    if sport.id in options_by_sport or sport_codes is not None:
                        level = self.level_strategy.calculate(options_by_sport.get(sport.id, []))
                        self.profile_repo.upsert_user_sport(
                            user=user, sport=sport, initial_level=level
                        )

        logger.info("Profile updated user_id=%s", user.id)
        return self.get_my_profile(user=user)

    def get_public_profile(self, *, viewer: User, target_public_id: str) -> User:
        target = self.profile_repo.get_user_by_public_id(target_public_id)
        if target is None:
            raise NotFoundDomainError(
                message_key="profile.not_found", code="PROFILE_NOT_FOUND"
            )
        if target.id != viewer.id and self.block_repo.is_blocked_between(viewer.id, target.id):
            raise NotFoundDomainError(
                message_key="profile.not_found", code="PROFILE_NOT_FOUND"
            )
        return target

    def search_players(
        self, *, viewer: User, query: str | None = None, sport_code: str | None = None
    ) -> Sequence[User]:
        excluded = self.block_repo.get_blocked_relation_ids(viewer.id)
        return self.profile_repo.search_players(
            viewer_id=viewer.id,
            excluded_user_ids=excluded,
            query=query,
            sport_code=sport_code,
        )


class SettingsService:
    """Single Responsibility: User settings and language preference updates."""

    def __init__(
        self,
        settings_repo: SettingsRepositoryProtocol,
        user_repo: UserRepositoryProtocol,
    ):
        self.settings_repo = settings_repo
        self.user_repo = user_repo

    def get_settings(self, *, user: User) -> UserSettings:
        return self.settings_repo.get_or_create_settings(user)

    def update_settings(self, *, user: User, payload: dict[str, Any]) -> UserSettings:
        with transaction.atomic():
            if "language" in payload:
                user.language = payload["language"]
                self.user_repo.save(user, update_fields=["language"])

            user_settings = self.settings_repo.get_or_create_settings(user)
            for field in (
                "auto_level_post_enabled",
                "biometric_enabled",
                "share_location",
                "notify_push",
                "notify_email",
                "notify_nearby_games",
                "notify_chat",
                "search_radius_km",
            ):
                if field in payload:
                    setattr(user_settings, field, payload[field])
            self.settings_repo.save_settings(user_settings)

        logger.info("Settings updated user_id=%s", user.id)
        return user_settings


class BlockService:
    """Single Responsibility: Blocking and unblocking other users."""

    def __init__(
        self,
        block_repo: BlockRepositoryProtocol,
        profile_repo: ProfileRepositoryProtocol,
    ):
        self.block_repo = block_repo
        self.profile_repo = profile_repo

    def block_user(self, *, blocker: User, target_public_id: str) -> UserBlock:
        target = self.profile_repo.get_user_by_public_id(target_public_id)
        if target is None:
            raise NotFoundDomainError(
                message_key="profile.not_found", code="PROFILE_NOT_FOUND"
            )
        if target.id == blocker.id:
            raise ValidationDomainError(
                message_key="profile.block.self", code="CANNOT_BLOCK_SELF"
            )
        return self.block_repo.block(blocker=blocker, blocked=target)

    def unblock_user(self, *, blocker: User, target_public_id: str) -> None:
        target = self.profile_repo.get_user_by_public_id(target_public_id)
        if target is None:
            raise NotFoundDomainError(
                message_key="profile.not_found", code="PROFILE_NOT_FOUND"
            )
        self.block_repo.unblock(blocker=blocker, blocked=target)

    def list_blocked(self, *, blocker: User) -> Sequence[UserBlock]:
        return self.block_repo.list_blocked(blocker=blocker)


# ---------------------------------------------------------------------------
# Composition / Factory helpers (DI Wiring)
# ---------------------------------------------------------------------------

def build_profile_service(
    level_strategy: InitialLevelStrategyProtocol | None = None,
) -> ProfileService:
    return ProfileService(
        profile_repo=DjangoProfileRepository(),
        sport_repo=DjangoSportRepository(),
        settings_repo=DjangoSettingsRepository(),
        block_repo=DjangoBlockRepository(),
        user_repo=DjangoUserRepository(),
        level_strategy=level_strategy or WeightedAverageLevelStrategy(),
    )


def build_settings_service() -> SettingsService:
    return SettingsService(
        settings_repo=DjangoSettingsRepository(),
        user_repo=DjangoUserRepository(),
    )


def build_block_service() -> BlockService:
    return BlockService(
        block_repo=DjangoBlockRepository(),
        profile_repo=DjangoProfileRepository(),
    )
