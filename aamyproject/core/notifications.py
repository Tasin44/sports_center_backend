"""
Email notification abstraction (DIP + Strategy/Adapter Pattern).
Services depend on EmailSenderProtocol, never directly on Django's send_mail.
"""

import logging
from typing import Protocol
from django.conf import settings
from django.core.mail import send_mail

logger = logging.getLogger(__name__)


class EmailSenderProtocol(Protocol):
    def send(self, *, to_email: str, subject: str, body: str) -> None: ...


class DjangoEmailSender:
    """Default concrete email sender backed by Django's configured EMAIL_BACKEND."""

    def send(self, *, to_email: str, subject: str, body: str) -> None:
        send_mail(
            subject=subject,
            message=body,
            from_email=settings.DEFAULT_FROM_EMAIL,
            recipient_list=[to_email],
            fail_silently=False,
        )
        logger.info("Email dispatched to=%s subject=%s", to_email, subject)
