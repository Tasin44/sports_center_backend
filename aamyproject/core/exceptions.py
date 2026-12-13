"""
Domain exceptions + centralized DRF exception handler (Fail Fast + DRY).
Services raise DomainException subclasses; they never import DRF Response.
"""

from typing import Any
from rest_framework import status
from rest_framework.response import Response
from rest_framework.views import exception_handler as drf_exception_handler

from core.i18n import resolve_language, translate


class DomainException(Exception):
    default_code = "DOMAIN_ERROR"
    default_message_key = "common.internal_error"
    status_code = status.HTTP_400_BAD_REQUEST

    def __init__(
        self,
        message_key: str | None = None,
        code: str | None = None,
        status_code: int | None = None,
        details: dict[str, Any] | None = None,
        params: dict[str, Any] | None = None,
    ):
        self.message_key = message_key or self.default_message_key
        self.code = code or self.default_code
        if status_code is not None:
            self.status_code = status_code
        self.details = details or {}
        self.params = params or {}
        super().__init__(self.message_key)


class ValidationDomainError(DomainException):
    default_code = "VALIDATION_ERROR"
    default_message_key = "common.validation_error"
    status_code = status.HTTP_400_BAD_REQUEST


class AuthenticationDomainError(DomainException):
    default_code = "AUTHENTICATION_ERROR"
    default_message_key = "auth.login.invalid_credentials"
    status_code = status.HTTP_401_UNAUTHORIZED


class PermissionDomainError(DomainException):
    default_code = "PERMISSION_DENIED"
    default_message_key = "common.forbidden"
    status_code = status.HTTP_403_FORBIDDEN


class NotFoundDomainError(DomainException):
    default_code = "NOT_FOUND"
    default_message_key = "common.not_found"
    status_code = status.HTTP_404_NOT_FOUND


class ConflictDomainError(DomainException):
    default_code = "CONFLICT"
    default_message_key = "common.validation_error"
    status_code = status.HTTP_409_CONFLICT


class RateLimitDomainError(DomainException):
    default_code = "RATE_LIMITED"
    default_message_key = "auth.otp.rate_limited"
    status_code = status.HTTP_429_TOO_MANY_REQUESTS


def custom_exception_handler(exc: Exception, context: dict[str, Any]) -> Response | None:
    request = context.get("request")
    user = getattr(request, "user", None) if request else None
    language = resolve_language(request=request, user=user)

    if isinstance(exc, DomainException):
        return Response(
            {
                "success": False,
                "error": {
                    "code": exc.code,
                    "message_key": exc.message_key,
                    "message": translate(exc.message_key, language=language, params=exc.params),
                    "details": exc.details,
                },
            },
            status=exc.status_code,
        )

    response = drf_exception_handler(exc, context)
    if response is not None:
        return Response(
            {
                "success": False,
                "error": {
                    "code": "REQUEST_ERROR",
                    "message_key": "common.validation_error",
                    "message": translate("common.validation_error", language=language),
                    "details": response.data,
                },
            },
            status=response.status_code,
        )

    return None
