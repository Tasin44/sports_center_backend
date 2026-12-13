from rest_framework.throttling import SimpleRateThrottle


class StrictAuthRateThrottle(SimpleRateThrottle):
    scope = "auth_strict"

    def get_cache_key(self, request, view):
        return self.get_ident(request)


class OtpResendRateThrottle(SimpleRateThrottle):
    scope = "otp_resend"

    def get_cache_key(self, request, view):
        return self.get_ident(request)
