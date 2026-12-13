"""
profileapp Protocols / Interfaces (DIP + ISP + Strategy Pattern).
"""

from decimal import Decimal
from typing import Protocol, Sequence

from authapp.models import User
from profileapp.models import (
    QuestionOption,
    Sport,
    UserBlock,
    UserProfile,
    UserSettings,
    UserSport,
    UserSportAnswer,
)


class InitialLevelStrategyProtocol(Protocol):
    """Strategy Pattern (OCP): computes initial 1.00–10.00 level from chosen options."""

    def calculate(self, options: Sequence[QuestionOption]) -> Decimal: ...


class SportRepositoryProtocol(Protocol):
    def get_active_sports_with_questions(self) -> Sequence[Sport]: ...
    def get_active_by_codes(self, codes: Sequence[str]) -> Sequence[Sport]: ...
    def get_options_by_ids(self, option_ids: Sequence[int]) -> Sequence[QuestionOption]: ...


class ProfileRepositoryProtocol(Protocol):
    def get_or_create_profile(self, user: User) -> UserProfile: ...
    def save_profile(self, profile: UserProfile) -> UserProfile: ...
    def get_user_sports(self, user: User) -> Sequence[UserSport]: ...
    def upsert_user_sport(
        self, *, user: User, sport: Sport, initial_level: Decimal
    ) -> UserSport: ...
    def upsert_answers(
        self, *, user: User, question_option_pairs: Sequence[tuple[int, int]]
    ) -> Sequence[UserSportAnswer]: ...
    def get_user_by_public_id(self, public_id: str) -> User | None: ...
    def search_players(
        self,
        *,
        viewer_id: int,
        excluded_user_ids: set[int],
        query: str | None,
        sport_code: str | None,
    ) -> Sequence[User]: ...


class SettingsRepositoryProtocol(Protocol):
    def get_or_create_settings(self, user: User) -> UserSettings: ...
    def save_settings(self, user_settings: UserSettings) -> UserSettings: ...


class BlockRepositoryProtocol(Protocol):
    def is_blocked_between(self, user_a_id: int, user_b_id: int) -> bool: ...
    def get_blocked_relation_ids(self, user_id: int) -> set[int]: ...
    def block(self, blocker: User, blocked: User) -> UserBlock: ...
    def unblock(self, blocker: User, blocked: User) -> bool: ...
    def list_blocked(self, blocker: User) -> Sequence[UserBlock]: ...
