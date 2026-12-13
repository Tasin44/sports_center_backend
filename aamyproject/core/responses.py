"""
Consistent API success response builder (DRY).
"""

from typing import Any
from rest_framework import status
from rest_framework.response import Response

from core.i18n import resolve_language, translate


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
    lang = resolve_language(request=request, user=user, explicit=language)
    return Response(
        {
            "success": True,
            "message_key": message_key,
            "message": translate(message_key, language=lang, params=params),
            "data": data if data is not None else {},
        },
        status=status_code,
    )
