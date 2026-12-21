"""
authapp Serializers (Input validation & output representation ONLY — zero business logic).
"""

from django.contrib.auth.password_validation import validate_password
from rest_framework import serializers

from authapp.models import LANGUAGE_CHOICES, PolicyDocument, User


class SignupSerializer(serializers.Serializer):
    full_name = serializers.CharField(max_length=100)
    date_of_birth = serializers.DateField(required=False, allow_null=True)
    gender = serializers.ChoiceField(
        choices=User.Gender.choices, required=False, allow_null=True
    )
    # phone = serializers.CharField(max_length=30, required=False, allow_blank=True, allow_null=True)
    username = serializers.CharField(max_length=30, required=False, allow_blank=True, allow_null=True)
    email = serializers.EmailField(max_length=255)
    password = serializers.CharField(write_only=True, min_length=8, max_length=128)
    confirm_password = serializers.CharField(write_only=True, min_length=8, max_length=128)
    language = serializers.ChoiceField(choices=LANGUAGE_CHOICES, default="fr")
    accept_privacy_policy = serializers.BooleanField(default=False)
    accept_terms_of_service = serializers.BooleanField(default=False)

    def validate(self, attrs):
        if attrs["password"] != attrs["confirm_password"]:
            raise serializers.ValidationError(
                {"confirm_password": "Password and confirm password do not match."}
            )
        validate_password(attrs["password"])
        return attrs


class VerifyOtpSerializer(serializers.Serializer):
    email = serializers.EmailField(max_length=255)
    otp = serializers.RegexField(regex=r"^\d{6}$", max_length=6, min_length=6)


class ResendOtpSerializer(serializers.Serializer):
    email = serializers.EmailField(max_length=255)


class LoginSerializer(serializers.Serializer):
    email = serializers.EmailField(max_length=255)
    password = serializers.CharField(write_only=True)


class LogoutSerializer(serializers.Serializer):
    refresh = serializers.CharField()


class ForgotPasswordSerializer(serializers.Serializer):
    email = serializers.EmailField(max_length=255)


class ResetPasswordSerializer(serializers.Serializer):
    email = serializers.EmailField(max_length=255)
    otp = serializers.RegexField(regex=r"^\d{6}$", max_length=6, min_length=6)
    new_password = serializers.CharField(write_only=True, min_length=8, max_length=128)
    confirm_password = serializers.CharField(write_only=True, min_length=8, max_length=128)

    def validate(self, attrs):
        if attrs["new_password"] != attrs["confirm_password"]:
            raise serializers.ValidationError(
                {"confirm_password": "Password and confirm password do not match."}
            )
        validate_password(attrs["new_password"])
        return attrs


class AcceptPolicySerializer(serializers.Serializer):
    policy_document_ids = serializers.ListField(
        child=serializers.IntegerField(min_value=1),
        allow_empty=False,
    )


class PolicyDocumentSerializer(serializers.ModelSerializer):
    content_url = serializers.SerializerMethodField()
    content_body = serializers.SerializerMethodField()

    class Meta:
        model = PolicyDocument
        fields = ["id", "doc_type", "version", "published_at", "content_url", "content_body"]

    def _get_translation(self, obj: PolicyDocument):
        lang = self.context.get("language", "fr")
        translations = {t.language: t for t in obj.translations.all()}
        return translations.get(lang) or translations.get("en") or next(iter(translations.values()), None)

    def get_content_url(self, obj: PolicyDocument):
        tr = self._get_translation(obj)
        return tr.content_url if tr else None

    def get_content_body(self, obj: PolicyDocument):
        tr = self._get_translation(obj)
        return tr.content_body if tr else None


class UserSummarySerializer(serializers.ModelSerializer):
    is_email_verified = serializers.BooleanField(read_only=True)
    profile_image_url = serializers.SerializerMethodField()

    class Meta:
        model = User
        fields = [
            "public_id",
            "role",
            "username",
            "full_name",
            "email",
            "date_of_birth",
            "gender",
            "profile_image_url",
            "language",
            "is_email_verified",
            "status",
        ]

    def get_profile_image_url(self, obj: User) -> str | None:
        if obj.profile_image:
            request = self.context.get("request")
            return request.build_absolute_uri(obj.profile_image.url) if request else obj.profile_image.url
        return obj.profile_image_url
