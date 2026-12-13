"""
Consistent API response structure across every app (DRY).
Format:
{
    "success": true | false,
    "statusCode": 200,
    "message": "...",
    "data": ...,
    "timestamp": "ISO-8601 UTC"
}
"""

from typing import Any
from django.utils import timezone
from rest_framework import status
from rest_framework.response import Response

from core.i18n import resolve_language, translate


class StandardResponseMixin:
    """Mixin for consistent API responses across every app."""

    def success_response(self, data: Any = None, message: str = "Success", status_code: int = 200) -> Response:
        return Response(
            {
                "success": True,
                "statusCode": status_code,
                "message": message,
                "data": data,
                "timestamp": timezone.now().isoformat(),
            },
            status=status_code,
        )

    def error_response(self, message: str, status_code: int = 400, data: Any = None) -> Response:
        detail = self.extract_first_error(data)
        if detail and detail not in message:
            message = f"{message}: {detail}"
        return Response(
            {
                "success": False,
                "statusCode": status_code,
                "message": message,
                "data": data,
                "timestamp": timezone.now().isoformat(),
            },
            status=status_code,
        )

    def extract_first_error(self, errors: Any) -> str | None:
        if isinstance(errors, dict):
            if "non_field_errors" in errors:
                extracted = self.extract_first_error(errors.get("non_field_errors"))
                if extracted:
                    return extracted
            for field, value in errors.items():
                if isinstance(value, list) and value:
                    nested = value[0]
                    if isinstance(nested, (dict, list)):
                        extracted = self.extract_first_error(nested)
                        if extracted:
                            return f"{field} :: {extracted}"
                    return f"{field} :: {nested}"
                if isinstance(value, str):
                    return f"{field} :: {value}"
                extracted = self.extract_first_error(value)
                if extracted:
                    return f"{field} :: {extracted}"
        elif isinstance(errors, list) and errors:
            extracted = self.extract_first_error(errors[0])
            if extracted:
                return extracted
        elif errors:
            return str(errors)
        return None


def extract_first_error(errors: Any) -> str:
    """Module-level helper kept for backward-compat call sites."""
    if isinstance(errors, dict):
        for _field, messages in errors.items():
            if isinstance(messages, list) and messages:
                return str(messages[0])
            if isinstance(messages, str):
                return messages
    return "Validation Error"


_responder = StandardResponseMixin()


def success_response(
    *,
    data: Any = None,
    message_key: str,
    request=None,
    user=None,
    language: str | None = None,
    params: dict[str, Any] | None = None,
    status_code: int = status.HTTP_200_OK,
) -> Response:
    """i18n-aware wrapper over StandardResponseMixin.success_response."""
    lang = resolve_language(request=request, user=user, explicit=language)
    message = translate(message_key, language=lang, params=params)
    return _responder.success_response(
        data=data if data is not None else {},
        message=message,
        status_code=status_code,
    )
