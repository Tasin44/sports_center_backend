from django.urls import path

from authapp.views import (
    AcceptPoliciesView,
    CurrentPoliciesView,
    ForgotPasswordView,
    LoginView,
    LogoutView,
    ResendOtpView,
    ResetPasswordView,
    SignupView,
    TokenRefreshView,
    VerifyOtpView,
)

app_name = "authapp"

urlpatterns = [
    path("signup/", SignupView.as_view(), name="signup"),
    path("verify-otp/", VerifyOtpView.as_view(), name="verify-otp"),
    path("resend-otp/", ResendOtpView.as_view(), name="resend-otp"),
    path("login/", LoginView.as_view(), name="login"),
    path("token/refresh/", TokenRefreshView.as_view(), name="token-refresh"),
    path("logout/", LogoutView.as_view(), name="logout"),
    path("forgot-password/", ForgotPasswordView.as_view(), name="forgot-password"),
    path("reset-password/", ResetPasswordView.as_view(), name="reset-password"),
    path("policies/current/", CurrentPoliciesView.as_view(), name="policies-current"),
    path("policies/accept/", AcceptPoliciesView.as_view(), name="policies-accept"),
]
