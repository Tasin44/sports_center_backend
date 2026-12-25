"""
authapp Thin Views (Presentation Layer ONLY).
Each view validates input via Serializer, delegates to a Service, and returns success_response.
"""

from django.conf import settings
from rest_framework import status
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.views import APIView
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.serializers import TokenRefreshSerializer

from core.exceptions import AuthenticationDomainError
from core.i18n import resolve_language
from core.responses import success_response
from core.throttling import OtpResendRateThrottle, StrictAuthRateThrottle
from authapp.serializers import (
    AcceptPolicySerializer,
    ForgotPasswordSerializer,
    LoginSerializer,
    LogoutSerializer,
    PolicyDocumentSerializer,
    ResendOtpSerializer,
    ResetPasswordSerializer,
    SignupSerializer,
    UserSummarySerializer,
    VerifyOtpSerializer,
)
from authapp.services import (
    build_auth_service,
    build_password_reset_service,
    build_policy_service,
)


def _extract_client_ip(request) -> str | None:
    forwarded = request.META.get("HTTP_X_FORWARDED_FOR")
    if forwarded:
        return forwarded.split(",")[0].strip()
    return request.META.get("REMOTE_ADDR")


class SignupView(APIView):
    
    permission_classes = [AllowAny]
    throttle_classes = [StrictAuthRateThrottle]

    def post(self, request):
        serializer = SignupSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data

        service = build_auth_service()
        user, otp_code = service.signup(
            full_name=data["full_name"],
            email=data["email"],
            password=data["password"],
            # phone=data.get("phone"),
            date_of_birth=data.get("date_of_birth"),
            gender=data.get("gender"),
            username=data.get("username"),
            language=data.get("language", resolve_language(request=request)),
            accept_privacy_policy=data["accept_privacy_policy"],
            accept_terms_of_service=data["accept_terms_of_service"],
            ip_address=_extract_client_ip(request),
        )
        response_data = {"user": UserSummarySerializer(user).data}
        if settings.DEBUG:
            response_data["otp"] = otp_code
        return success_response(
            data=response_data,
            message_key="auth.signup.success",
            request=request,
            language=user.language,
            status_code=status.HTTP_201_CREATED,
        )


class VerifyOtpView(APIView):
    permission_classes = [AllowAny]
    throttle_classes = [StrictAuthRateThrottle]

    def post(self, request):
        serializer = VerifyOtpSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        service = build_auth_service()
        user = service.verify_email_otp(
            email=serializer.validated_data["email"],
            otp_code=serializer.validated_data["otp"],
        )
        return success_response(
            data={"user": UserSummarySerializer(user).data},
            message_key="auth.otp.verified",
            request=request,
            language=user.language,
        )


class ResendOtpView(APIView):
    permission_classes = [AllowAny]
    throttle_classes = [OtpResendRateThrottle]

    def post(self, request):
        serializer = ResendOtpSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        service = build_auth_service()
        service.resend_verification_otp(email=serializer.validated_data["email"])
        return success_response(
            message_key="auth.otp.resent",
            request=request,
        )


class LoginView(APIView):
    permission_classes = [AllowAny]
    throttle_classes = [StrictAuthRateThrottle]

    def post(self, request):
        serializer = LoginSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        service = build_auth_service()
        result = service.login(
            email=serializer.validated_data["email"],
            password=serializer.validated_data["password"],
        )
        user = result["user"]
        pending = PolicyDocumentSerializer(
            result["pending_policies"], many=True, context={"language": user.language}
        ).data
        return success_response(
            data={
                "user": UserSummarySerializer(user).data,
                "tokens": result["tokens"],
                "requires_policy_acceptance": result["requires_policy_acceptance"],
                "pending_policies": pending,
            },
            message_key="auth.login.success",
            request=request,
            user=user,
        )


class TokenRefreshView(APIView):
    permission_classes = [AllowAny]

    def post(self, request):
        serializer = TokenRefreshSerializer(data=request.data)
        try:
            serializer.is_valid(raise_exception=True)
        except TokenError as exc:
            raise AuthenticationDomainError(
                message_key="auth.token.invalid", code="INVALID_TOKEN"
            ) from exc

        return success_response(
            data=serializer.validated_data,
            message_key="auth.token.refreshed",
            request=request,
        )


class LogoutView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        serializer = LogoutSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        service = build_auth_service()
        service.logout(refresh_token=serializer.validated_data["refresh"])
        return success_response(
            message_key="auth.logout.success",
            request=request,
            user=request.user,
        )


class ForgotPasswordView(APIView):
    permission_classes = [AllowAny]
    throttle_classes = [StrictAuthRateThrottle]

    def post(self, request):
        serializer = ForgotPasswordSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        service = build_password_reset_service()
        service.forgot_password(email=serializer.validated_data["email"])
        return success_response(
            message_key="auth.password.forgot_sent",
            request=request,
        )


class ResetPasswordView(APIView):
    permission_classes = [AllowAny]
    throttle_classes = [StrictAuthRateThrottle]

    def post(self, request):
        serializer = ResetPasswordSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data

        service = build_password_reset_service()
        service.reset_password(
            email=data["email"],
            otp_code=data["otp"],
            new_password=data["new_password"],
        )
        return success_response(
            message_key="auth.password.reset_success",
            request=request,
        )


class CurrentPoliciesView(APIView):
    permission_classes = [AllowAny]

    def get(self, request):
        language = resolve_language(request=request, user=request.user)
        service = build_policy_service()
        policies = service.get_current_policies()
        return success_response(
            data={
                "policies": PolicyDocumentSerializer(
                    policies, many=True, context={"language": language}
                ).data
            },
            message_key="auth.policies.fetched",
            request=request,
            user=request.user,
        )


class AcceptPoliciesView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        serializer = AcceptPolicySerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        service = build_policy_service()
        accepted_ids = service.accept_policies(
            user=request.user,
            policy_ids=serializer.validated_data["policy_document_ids"],
            language=resolve_language(request=request, user=request.user),
            ip_address=_extract_client_ip(request),
        )
        return success_response(
            data={"accepted_policy_ids": accepted_ids},
            message_key="auth.policy.accepted",
            request=request,
            user=request.user,
        )
