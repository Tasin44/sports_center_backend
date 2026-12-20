"""
authapp Services (SRP + DIP + DI + Transaction Management + Security by Default).
Zero HTTP/DRF imports in this module.
"""

import logging
import secrets
from datetime import timedelta
from typing import Any, Sequence

from django.conf import settings
from django.contrib.auth.hashers import check_password, make_password
from django.db import transaction
from django.utils import timezone
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.tokens import RefreshToken

from core.exceptions import (
    AuthenticationDomainError,
    ConflictDomainError,
    NotFoundDomainError,
    PermissionDomainError,
    RateLimitDomainError,
    ValidationDomainError,
)
from core.i18n import translate
from core.notifications import DjangoEmailSender, EmailSenderProtocol
from authapp.interfaces import (
    OtpRepositoryProtocol,
    PolicyRepositoryProtocol,
    TokenIssuerProtocol,
    UserRepositoryProtocol,
)
from authapp.models import EmailOTP, PolicyDocument, User
from authapp.repositories import (
    DjangoOtpRepository,
    DjangoPolicyRepository,
    DjangoUserRepository,
)

logger = logging.getLogger(__name__)


class SimpleJwtTokenIssuer:
    """Concrete TokenIssuerProtocol backed by SimpleJWT."""

    def issue_tokens(self, user: User) -> dict[str, str]:
        refresh = RefreshToken.for_user(user)
        refresh["role"] = user.role
        refresh["public_id"] = str(user.public_id)
        return {
            "access": str(refresh.access_token),
            "refresh": str(refresh),
        }

    def revoke_refresh_token(self, refresh_token: str) -> None:
        try:
            token = RefreshToken(refresh_token)
            token.blacklist()
        except TokenError as exc:
            raise AuthenticationDomainError(
                message_key="auth.token.invalid", code="INVALID_TOKEN"
            ) from exc


class OtpService:
    """Single Responsibility: OTP generation, hashing, rate-limiting, verification, email dispatch."""

    def __init__(
        self,
        otp_repo: OtpRepositoryProtocol,
        email_sender: EmailSenderProtocol,
    ):
        self.otp_repo = otp_repo
        self.email_sender = email_sender

    def _generate_numeric_code(self) -> str:
        length = getattr(settings, "OTP_LENGTH", 6)
        upper = 10**length
        return f"{secrets.randbelow(upper):0{length}d}"

    def issue_and_send(
        self,
        *,
        user: User,
        purpose: str,
        enforce_cooldown: bool = True,
    ) -> str:
        now = timezone.now()
        cooldown = getattr(settings, "OTP_RESEND_COOLDOWN_SECONDS", 120)

        if enforce_cooldown:
            latest = self.otp_repo.get_latest_for_user(user, purpose)
            if latest and (now - latest.created_at).total_seconds() < cooldown:
                remaining = int(cooldown - (now - latest.created_at).total_seconds())
                raise RateLimitDomainError(
                    message_key="auth.otp.rate_limited",
                    code="OTP_COOLDOWN",
                    details={"retry_after_seconds": max(remaining, 1)},
                )

        raw_code = self._generate_numeric_code()
        expiry_hours = getattr(settings, "OTP_EXPIRY_HOURS", 24)

        with transaction.atomic():
            self.otp_repo.invalidate_previous(user, purpose, consumed_at=now)
            self.otp_repo.create(
                user=user,
                purpose=purpose,
                code_hash=make_password(raw_code),
                expires_at=now + timedelta(hours=expiry_hours),
            )

        if purpose == EmailOTP.Purpose.EMAIL_VERIFICATION:
            subject_key = "email.verify.subject"
            body_key = "email.verify.body"
        else:
            subject_key = "email.reset.subject"
            body_key = "email.reset.body"

        self.email_sender.send(
            to_email=user.email,
            subject=translate(subject_key, language=user.language),
            body=translate(body_key, language=user.language, params={"code": raw_code}),
        )
        logger.info("OTP issued user_id=%s purpose=%s", user.id, purpose)
        return raw_code

    def verify_and_consume(self, *, user: User, purpose: str, raw_code: str) -> None:
        now = timezone.now()
        max_attempts = getattr(settings, "OTP_MAX_ATTEMPTS", 5)
        failure_error: ValidationDomainError | None = None

        with transaction.atomic():
            otp = self.otp_repo.get_latest_active_for_update(user, purpose)
            if otp is None:
                failure_error = ValidationDomainError(
                    message_key="auth.otp.invalid", code="OTP_INVALID"
                )
            elif otp.expires_at <= now:
                otp.consumed_at = now
                self.otp_repo.save(otp, update_fields=["consumed_at"])
                failure_error = ValidationDomainError(
                    message_key="auth.otp.expired", code="OTP_EXPIRED"
                )
            elif otp.attempts >= max_attempts:
                otp.consumed_at = now
                self.otp_repo.save(otp, update_fields=["consumed_at"])
                failure_error = ValidationDomainError(
                    message_key="auth.otp.too_many_attempts", code="OTP_TOO_MANY_ATTEMPTS"
                )
            elif not check_password(raw_code, otp.code_hash):
                otp.attempts += 1
                update_fields = ["attempts"]
                if otp.attempts >= max_attempts:
                    otp.consumed_at = now
                    update_fields.append("consumed_at")
                self.otp_repo.save(otp, update_fields=update_fields)
                failure_error = ValidationDomainError(
                    message_key="auth.otp.invalid", code="OTP_INVALID"
                )
            else:
                otp.consumed_at = now
                self.otp_repo.save(otp, update_fields=["consumed_at"])
                logger.info("OTP consumed user_id=%s purpose=%s", user.id, purpose)

        # Raise AFTER transaction commits so failed-attempt increments persist
        if failure_error is not None:
            raise failure_error


class PolicyService:
    """Single Responsibility: nLPD / GDPR policy version tracking and acceptance."""

    def __init__(self, policy_repo: PolicyRepositoryProtocol):
        self.policy_repo = policy_repo

    def get_current_policies(self) -> Sequence[PolicyDocument]:
        return self.policy_repo.get_current_policies()

    def record_current_policies_for_user(
        self,
        *,
        user: User,
        language: str,
        ip_address: str | None,
    ) -> None:
        current = self.policy_repo.get_current_policies()
        for doc in current:
            self.policy_repo.record_acceptance(
                user=user,
                policy=doc,
                language=language,
                ip_address=ip_address,
            )

    def get_missing_current_policies(self, user: User) -> list[PolicyDocument]:
        current = list(self.policy_repo.get_current_policies())
        if not current:
            return []
        current_ids = [doc.id for doc in current]
        accepted_ids = self.policy_repo.get_accepted_policy_ids(user, current_ids)
        return [doc for doc in current if doc.id not in accepted_ids]

    def accept_policies(
        self,
        *,
        user: User,
        policy_ids: Sequence[int],
        language: str,
        ip_address: str | None,
    ) -> list[int]:
        docs = list(self.policy_repo.get_by_ids(policy_ids))
        if len(docs) != len(set(policy_ids)):
            raise NotFoundDomainError(
                message_key="auth.policy.not_found", code="POLICY_NOT_FOUND"
            )
        with transaction.atomic():
            for doc in docs:
                self.policy_repo.record_acceptance(
                    user=user,
                    policy=doc,
                    language=language,
                    ip_address=ip_address,
                )
        return [doc.id for doc in docs]


class AuthService:
    """Single Responsibility: Signup, email OTP verification, login, logout."""

    def __init__(
        self,
        user_repo: UserRepositoryProtocol,
        otp_service: OtpService,
        policy_service: PolicyService,
        token_issuer: TokenIssuerProtocol,
    ):
        self.user_repo = user_repo
        self.otp_service = otp_service
        self.policy_service = policy_service
        self.token_issuer = token_issuer

    def signup(
        self,
        *,
        full_name: str,
        email: str,
        password: str,
        # phone: str | None = None,
        date_of_birth=None,
        gender: str | None = None,
        username: str | None = None,
        language: str = "fr",
        accept_privacy_policy: bool = False,
        accept_terms_of_service: bool = False,
        ip_address: str | None = None,
    ) -> tuple[User, str]:
        # Fail Fast validations
        if not (accept_privacy_policy and accept_terms_of_service):
            raise ValidationDomainError(
                message_key="auth.policy.required", code="POLICY_ACCEPTANCE_REQUIRED"
            )

        normalized_email = email.strip().lower()
        if self.user_repo.exists_by_email(normalized_email):
            raise ConflictDomainError(
                message_key="auth.email.already_exists", code="EMAIL_ALREADY_EXISTS"
            )

        normalized_username = username.strip() if username else None
        if normalized_username and self.user_repo.exists_by_username(normalized_username):
            raise ConflictDomainError(
                message_key="auth.username.already_exists", code="USERNAME_ALREADY_EXISTS"
            )

        with transaction.atomic():
            user = self.user_repo.create_user(
                email=normalized_email,
                password=password,
                full_name=full_name.strip(),
                # phone=phone.strip() if phone else None,
                date_of_birth=date_of_birth,
                gender=gender,
                username=normalized_username,
                language=language,
                role=User.Role.PLAYER,
                status=User.Status.ACTIVE,
            )
            self.policy_service.record_current_policies_for_user(
                user=user,
                language=language,
                ip_address=ip_address,
            )

        # Send 6-digit verification OTP after user creation
        raw_otp = self.otp_service.issue_and_send(
            user=user,
            purpose=EmailOTP.Purpose.EMAIL_VERIFICATION,
            enforce_cooldown=False,
        )
        logger.info("User signed up user_id=%s", user.id)
        return user, raw_otp

    def verify_email_otp(self, *, email: str, otp_code: str) -> User:
        user = self.user_repo.get_by_email(email)
        if user is None:
            raise ValidationDomainError(
                message_key="auth.otp.invalid", code="OTP_INVALID"
            )
        if user.is_email_verified:
            raise ConflictDomainError(
                message_key="auth.email.already_verified", code="EMAIL_ALREADY_VERIFIED"
            )

        self.otp_service.verify_and_consume(
            user=user,
            purpose=EmailOTP.Purpose.EMAIL_VERIFICATION,
            raw_code=otp_code,
        )
        with transaction.atomic():
            user.email_verified_at = timezone.now()
            self.user_repo.save(user, update_fields=["email_verified_at"])

        logger.info("Email verified user_id=%s", user.id)
        return user

    def resend_verification_otp(self, *, email: str) -> None:
        user = self.user_repo.get_by_email(email)
        if user is None:
            # Neutral behavior to avoid leaking registered emails
            return
        if user.is_email_verified:
            raise ConflictDomainError(
                message_key="auth.email.already_verified", code="EMAIL_ALREADY_VERIFIED"
            )
        self.otp_service.issue_and_send(
            user=user,
            purpose=EmailOTP.Purpose.EMAIL_VERIFICATION,
            enforce_cooldown=True,
        )

    def login(self, *, email: str, password: str) -> dict[str, Any]:
        user = self.user_repo.get_by_email(email)
        if user is None or not user.check_password(password):
            raise AuthenticationDomainError(
                message_key="auth.login.invalid_credentials", code="INVALID_CREDENTIALS"
            )

        if user.status == User.Status.DELETED or not user.is_active:
            raise PermissionDomainError(
                message_key="auth.login.account_deleted", code="ACCOUNT_DELETED"
            )

        if user.status == User.Status.SUSPENDED:
            if user.suspended_until is None or user.suspended_until > timezone.now():
                raise PermissionDomainError(
                    message_key="auth.login.account_suspended",
                    code="ACCOUNT_SUSPENDED",
                    details={
                        "suspended_until": (
                            user.suspended_until.isoformat()
                            if user.suspended_until
                            else None
                        )
                    },
                )
            # Suspension expired: auto-reactivate
            user.status = User.Status.ACTIVE
            user.suspended_until = None
            self.user_repo.save(user, update_fields=["status", "suspended_until"])

        if not user.is_email_verified:
            raise PermissionDomainError(
                message_key="auth.login.email_not_verified",
                code="EMAIL_NOT_VERIFIED",
            )

        user.last_login = timezone.now()
        self.user_repo.save(user, update_fields=["last_login"])

        tokens = self.token_issuer.issue_tokens(user)
        missing_policies = self.policy_service.get_missing_current_policies(user)
        logger.info("User logged in user_id=%s", user.id)

        return {
            "user": user,
            "tokens": tokens,
            "requires_policy_acceptance": len(missing_policies) > 0,
            "pending_policies": missing_policies,
        }

    def logout(self, *, refresh_token: str) -> None:
        self.token_issuer.revoke_refresh_token(refresh_token)


class PasswordResetService:
    """Single Responsibility: Forgot password & reset password flows."""

    def __init__(
        self,
        user_repo: UserRepositoryProtocol,
        otp_service: OtpService,
    ):
        self.user_repo = user_repo
        self.otp_service = otp_service

    def forgot_password(self, *, email: str) -> None:
        user = self.user_repo.get_by_email(email)
        if user is None or user.status == User.Status.DELETED:
            # Never reveal whether an account exists
            return
        self.otp_service.issue_and_send(
            user=user,
            purpose=EmailOTP.Purpose.PASSWORD_RESET,
            enforce_cooldown=True,
        )

    def reset_password(self, *, email: str, otp_code: str, new_password: str) -> None:
        user = self.user_repo.get_by_email(email)
        if user is None or user.status == User.Status.DELETED:
            raise ValidationDomainError(
                message_key="auth.otp.invalid", code="OTP_INVALID"
            )

        self.otp_service.verify_and_consume(
            user=user,
            purpose=EmailOTP.Purpose.PASSWORD_RESET,
            raw_code=otp_code,
        )
        with transaction.atomic():
            user.set_password(new_password)
            self.user_repo.save(user, update_fields=["password"])

        logger.info("Password reset completed user_id=%s", user.id)


# ---------------------------------------------------------------------------
# Composition / Factory helpers (DI Wiring)
# ---------------------------------------------------------------------------

def build_otp_service(email_sender: EmailSenderProtocol | None = None) -> OtpService:
    return OtpService(
        otp_repo=DjangoOtpRepository(),
        email_sender=email_sender or DjangoEmailSender(),
    )


def build_policy_service() -> PolicyService:
    return PolicyService(policy_repo=DjangoPolicyRepository())


def build_auth_service(
    email_sender: EmailSenderProtocol | None = None,
    token_issuer: TokenIssuerProtocol | None = None,
) -> AuthService:
    return AuthService(
        user_repo=DjangoUserRepository(),
        otp_service=build_otp_service(email_sender=email_sender),
        policy_service=build_policy_service(),
        token_issuer=token_issuer or SimpleJwtTokenIssuer(),
    )


def build_password_reset_service(
    email_sender: EmailSenderProtocol | None = None,
) -> PasswordResetService:
    return PasswordResetService(
        user_repo=DjangoUserRepository(),
        otp_service=build_otp_service(email_sender=email_sender),
    )
