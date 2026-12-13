"""
Server-side role and account state permissions (Security by Default).
"""

from rest_framework.permissions import BasePermission


class IsAdminRole(BasePermission):
    def has_permission(self, request, view) -> bool:
        user = request.user
        return bool(
            user
            and user.is_authenticated
            and getattr(user, "role", None) == "admin"
            and getattr(user, "status", None) == "active"
        )


class IsPlayerRole(BasePermission):
    def has_permission(self, request, view) -> bool:
        user = request.user
        return bool(
            user
            and user.is_authenticated
            and getattr(user, "role", None) == "player"
            and getattr(user, "status", None) == "active"
        )


class IsActiveVerifiedUser(BasePermission):
    def has_permission(self, request, view) -> bool:
        user = request.user
        return bool(
            user
            and user.is_authenticated
            and getattr(user, "status", None) == "active"
            and getattr(user, "email_verified_at", None) is not None
        )
