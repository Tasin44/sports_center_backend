"""
authapp Repositories (Repository Pattern — ONLY database queries, zero business logic).
"""

from datetime import datetime
from typing import Sequence

from core.repositories import BaseRepository
from authapp.models import EmailOTP, PolicyDocument, User, UserPolicyAcceptance


class DjangoUserRepository(BaseRepository[User]):
    model = User

    def get_by_email(self, email: str) -> User | None:
        return User.objects.filter(email=email.strip().lower()).first()

    def exists_by_email(self, email: str) -> bool:
        return User.objects.filter(email=email.strip().lower()).exists()

    def exists_by_username(self, username: str) -> bool:
        return User.objects.filter(username__iexact=username.strip()).exists()

    def create_user(self, *, email: str, password: str, **extra_fields) -> User:
        return User.objects.create_user(email=email, password=password, **extra_fields)


class DjangoOtpRepository(BaseRepository[EmailOTP]):
    model = EmailOTP

    def get_latest_for_user(self, user: User, purpose: str) -> EmailOTP | None:
        return (
            EmailOTP.objects.filter(user=user, purpose=purpose)
            .order_by("-created_at")
            .first()
        )

    def get_latest_active_for_update(self, user: User, purpose: str) -> EmailOTP | None:
        return (
            EmailOTP.objects.select_for_update()
            .filter(user=user, purpose=purpose, consumed_at__isnull=True)
            .order_by("-created_at")
            .first()
        )

    def invalidate_previous(self, user: User, purpose: str, consumed_at: datetime) -> None:
        EmailOTP.objects.filter(
            user=user, purpose=purpose, consumed_at__isnull=True
        ).update(consumed_at=consumed_at)


class DjangoPolicyRepository(BaseRepository[PolicyDocument]):
    model = PolicyDocument

    def get_current_policies(self) -> Sequence[PolicyDocument]:
        return list(
            PolicyDocument.objects.filter(is_current=True).prefetch_related("translations")
        )

    def get_by_ids(self, ids: Sequence[int]) -> Sequence[PolicyDocument]:
        return list(PolicyDocument.objects.filter(id__in=ids))

    def get_accepted_policy_ids(self, user: User, policy_ids: Sequence[int]) -> set[int]:
        return set(
            UserPolicyAcceptance.objects.filter(
                user=user, policy_document_id__in=policy_ids
            ).values_list("policy_document_id", flat=True)
        )

    def record_acceptance(
        self,
        *,
        user: User,
        policy: PolicyDocument,
        language: str,
        ip_address: str | None,
    ) -> UserPolicyAcceptance:
        acceptance, _ = UserPolicyAcceptance.objects.get_or_create(
            user=user,
            policy_document=policy,
            defaults={"language": language, "ip_address": ip_address},
        )
        return acceptance
