"""
profileapp Repositories (ONLY ORM queries with select_related / prefetch_related).
"""

from decimal import Decimal
from typing import Sequence

from django.db.models import Prefetch, Q

from authapp.models import User
from core.repositories import BaseRepository
from profileapp.models import (
    QuestionOption,
    Sport,
    SportQuestion,
    UserBlock,
    UserProfile,
    UserSettings,
    UserSport,
    UserSportAnswer,
)


class DjangoSportRepository(BaseRepository[Sport]):
    model = Sport

    def get_active_sports_with_questions(self) -> Sequence[Sport]:
        active_questions = SportQuestion.objects.filter(is_active=True).prefetch_related("options")
        return list(
            Sport.objects.filter(is_active=True)
            .select_related("rating_config")
            .prefetch_related(Prefetch("questions", queryset=active_questions))
        )

    def get_active_by_codes(self, codes: Sequence[str]) -> Sequence[Sport]:
        normalized = [c.strip().lower() for c in codes]
        return list(Sport.objects.filter(code__in=normalized, is_active=True))

    def get_options_by_ids(self, option_ids: Sequence[int]) -> Sequence[QuestionOption]:
        return list(
            QuestionOption.objects.filter(id__in=option_ids).select_related(
                "question", "question__sport"
            )
        )


class DjangoProfileRepository(BaseRepository[UserProfile]):
    model = UserProfile

    def get_or_create_profile(self, user: User) -> UserProfile:
        profile, _ = UserProfile.objects.get_or_create(user=user)
        return profile

    def save_profile(self, profile: UserProfile) -> UserProfile:
        profile.save()
        return profile

    def get_user_sports(self, user: User) -> Sequence[UserSport]:
        return list(
            UserSport.objects.filter(user=user).select_related("sport").order_by("sport_id")
        )

    def upsert_user_sport(
        self, *, user: User, sport: Sport, initial_level: Decimal
    ) -> UserSport:
        user_sport, created = UserSport.objects.get_or_create(
            user=user,
            sport=sport,
            defaults={"level": initial_level, "initial_level": initial_level},
        )
        if not created and user_sport.rated_matches_count == 0:
            # Update initial level only if player has not played any rated match yet
            user_sport.initial_level = initial_level
            user_sport.level = initial_level
            user_sport.save(update_fields=["initial_level", "level", "updated_at"])
        return user_sport

    def upsert_answers(
        self, *, user: User, question_option_pairs: Sequence[tuple[int, int]]
    ) -> Sequence[UserSportAnswer]:
        saved: list[UserSportAnswer] = []
        for question_id, option_id in question_option_pairs:
            answer, _ = UserSportAnswer.objects.update_or_create(
                user=user,
                question_id=question_id,
                defaults={"option_id": option_id},
            )
            saved.append(answer)
        return saved

    def get_user_by_public_id(self, public_id: str) -> User | None:
        return (
            User.objects.filter(public_id=public_id, status=User.Status.ACTIVE)
            .select_related("profile", "settings")
            .prefetch_related(
                Prefetch(
                    "user_sports",
                    queryset=UserSport.objects.select_related("sport").order_by("sport_id"),
                )
            )
            .first()
        )

    def search_players(
        self,
        *,
        viewer_id: int,
        excluded_user_ids: set[int],
        query: str | None,
        sport_code: str | None,
    ) -> Sequence[User]:
        qs = (
            User.objects.filter(
                role=User.Role.PLAYER,
                status=User.Status.ACTIVE,
                email_verified_at__isnull=False,
            )
            .exclude(id__in=excluded_user_ids | {viewer_id})
            .select_related("profile")
            .prefetch_related(
                Prefetch(
                    "user_sports",
                    queryset=UserSport.objects.select_related("sport").order_by("sport_id"),
                )
            )
        )
        if query:
            q = query.strip()
            qs = qs.filter(Q(full_name__icontains=q) | Q(username__icontains=q))
        if sport_code:
            qs = qs.filter(user_sports__sport__code=sport_code.strip().lower()).distinct()
        return list(qs.order_by("full_name")[:50])


class DjangoSettingsRepository(BaseRepository[UserSettings]):
    model = UserSettings

    def get_or_create_settings(self, user: User) -> UserSettings:
        user_settings, _ = UserSettings.objects.get_or_create(user=user)
        return user_settings

    def save_settings(self, user_settings: UserSettings) -> UserSettings:
        user_settings.save()
        return user_settings


class DjangoBlockRepository(BaseRepository[UserBlock]):
    model = UserBlock

    def is_blocked_between(self, user_a_id: int, user_b_id: int) -> bool:
        return UserBlock.objects.filter(
            Q(blocker_id=user_a_id, blocked_id=user_b_id)
            | Q(blocker_id=user_b_id, blocked_id=user_a_id)
        ).exists()

    def get_blocked_relation_ids(self, user_id: int) -> set[int]:
        blocked_by_me = set(
            UserBlock.objects.filter(blocker_id=user_id).values_list("blocked_id", flat=True)
        )
        blocking_me = set(
            UserBlock.objects.filter(blocked_id=user_id).values_list("blocker_id", flat=True)
        )
        return blocked_by_me | blocking_me

    def block(self, blocker: User, blocked: User) -> UserBlock:
        record, _ = UserBlock.objects.get_or_create(blocker=blocker, blocked=blocked)
        return record

    def unblock(self, blocker: User, blocked: User) -> bool:
        deleted, _ = UserBlock.objects.filter(blocker=blocker, blocked=blocked).delete()
        return deleted > 0

    def list_blocked(self, blocker: User) -> Sequence[UserBlock]:
        return list(
            UserBlock.objects.filter(blocker=blocker)
            .select_related("blocked")
            .order_by("-created_at")
        )
