"""
authapp models aligned with db.sql (users, email_otps, policy_documents,
policy_document_translations, user_policy_acceptances, device_tokens).
"""

import uuid
from django.contrib.auth.models import AbstractBaseUser, BaseUserManager, PermissionsMixin
from django.db import models
from django.utils import timezone


LANGUAGE_CHOICES = [
    ("fr", "French"),
    ("en", "English"),
    ("es", "Spanish"),
    ("de", "German"),
    ("it", "Italian"),
    ("ar", "Arabic"),
]


class UserManager(BaseUserManager):
    def create_user(self, email: str, password: str | None = None, **extra_fields):
        if not email:
            raise ValueError("Email is required.")
        email = self.normalize_email(email).lower()
        user = self.model(email=email, **extra_fields)
        if password:
            user.set_password(password)
        else:
            user.set_unusable_password()
        user.save(using=self._db)
        return user

    def create_superuser(self, email: str, password: str | None = None, **extra_fields):
        extra_fields.setdefault("role", User.Role.ADMIN)
        extra_fields.setdefault("is_staff", True)
        extra_fields.setdefault("is_superuser", True)
        extra_fields.setdefault("email_verified_at", timezone.now())
        extra_fields.setdefault("full_name", "Admin")
        return self.create_user(email=email, password=password, **extra_fields)


class User(AbstractBaseUser, PermissionsMixin):
    class Role(models.TextChoices):
        PLAYER = "player", "Player"
        ADMIN = "admin", "Admin"

    class Gender(models.TextChoices):
        MALE = "male", "Male"
        FEMALE = "female", "Female"
        OTHER = "other", "Other"

    class Status(models.TextChoices):
        ACTIVE = "active", "Active"
        SUSPENDED = "suspended", "Suspended"
        DELETED = "deleted", "Deleted"

    public_id = models.UUIDField(default=uuid.uuid4, unique=True, editable=False)
    role = models.CharField(max_length=10, choices=Role.choices, default=Role.PLAYER)
    username = models.CharField(max_length=30, unique=True, null=True, blank=True)
    full_name = models.CharField(max_length=100)
    email = models.EmailField(max_length=255, unique=True)
    phone = models.CharField(max_length=30, null=True, blank=True)
    phone_verified_at = models.DateTimeField(null=True, blank=True)
    date_of_birth = models.DateField(null=True, blank=True)
    gender = models.CharField(max_length=10, choices=Gender.choices, null=True, blank=True)
    profile_image_url = models.URLField(max_length=500, null=True, blank=True)
    language = models.CharField(max_length=2, choices=LANGUAGE_CHOICES, default="fr")
    email_verified_at = models.DateTimeField(null=True, blank=True)
    status = models.CharField(max_length=12, choices=Status.choices, default=Status.ACTIVE)
    suspended_until = models.DateTimeField(null=True, blank=True)
    is_staff = models.BooleanField(default=False)
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    deleted_at = models.DateTimeField(null=True, blank=True)

    objects = UserManager()

    USERNAME_FIELD = "email"
    REQUIRED_FIELDS = ["full_name"]

    class Meta:
        db_table = "users"
        indexes = [
            models.Index(fields=["role", "status"], name="idx_users_role_status"),
            models.Index(fields=["created_at"], name="idx_users_created"),
        ]

    @property
    def is_email_verified(self) -> bool:
        return self.email_verified_at is not None

    def __str__(self) -> str:
        return f"{self.full_name} <{self.email}>"


class EmailOTP(models.Model):
    class Purpose(models.TextChoices):
        EMAIL_VERIFICATION = "email_verification", "Email Verification"
        PASSWORD_RESET = "password_reset", "Password Reset"

    user = models.ForeignKey(User, on_delete=models.CASCADE, related_name="email_otps")
    purpose = models.CharField(max_length=25, choices=Purpose.choices)
    code_hash = models.CharField(max_length=255)
    expires_at = models.DateTimeField()
    attempts = models.PositiveSmallIntegerField(default=0)
    consumed_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "email_otps"
        indexes = [
            models.Index(fields=["user", "purpose", "created_at"], name="idx_otp_user"),
        ]


class PolicyDocument(models.Model):
    class DocType(models.TextChoices):
        PRIVACY_POLICY = "privacy_policy", "Privacy Policy"
        TERMS_OF_SERVICE = "terms_of_service", "Terms of Service"

    doc_type = models.CharField(max_length=25, choices=DocType.choices)
    version = models.CharField(max_length=20)
    is_current = models.BooleanField(default=False)
    published_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True, related_name="published_policies"
    )
    published_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "policy_documents"
        constraints = [
            models.UniqueConstraint(fields=["doc_type", "version"], name="uq_policy_doc_version"),
        ]
        indexes = [
            models.Index(fields=["doc_type", "is_current"], name="idx_policy_current"),
        ]

    def __str__(self) -> str:
        return f"{self.doc_type} v{self.version}"


class PolicyDocumentTranslation(models.Model):
    document = models.ForeignKey(
        PolicyDocument, on_delete=models.CASCADE, related_name="translations"
    )
    language = models.CharField(max_length=2, choices=LANGUAGE_CHOICES)
    content_url = models.URLField(max_length=500, null=True, blank=True)
    content_body = models.TextField(null=True, blank=True)

    class Meta:
        db_table = "policy_document_translations"
        constraints = [
            models.UniqueConstraint(
                fields=["document", "language"], name="uq_policy_translation_lang"
            ),
        ]


class UserPolicyAcceptance(models.Model):
    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="policy_acceptances"
    )
    policy_document = models.ForeignKey(
        PolicyDocument, on_delete=models.PROTECT, related_name="acceptances"
    )
    language = models.CharField(max_length=2, choices=LANGUAGE_CHOICES, null=True, blank=True)
    accepted_at = models.DateTimeField(auto_now_add=True)
    ip_address = models.GenericIPAddressField(null=True, blank=True)

    class Meta:
        db_table = "user_policy_acceptances"
        constraints = [
            models.UniqueConstraint(
                fields=["user", "policy_document"], name="uq_user_policy_accept"
            ),
        ]


class DeviceToken(models.Model):
    class Platform(models.TextChoices):
        IOS = "ios", "iOS"
        ANDROID = "android", "Android"
        WEB = "web", "Web"

    user = models.ForeignKey(User, on_delete=models.CASCADE, related_name="device_tokens")
    platform = models.CharField(max_length=10, choices=Platform.choices)
    push_token = models.CharField(max_length=512, unique=True)
    last_seen_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "device_tokens"
        indexes = [
            models.Index(fields=["user"], name="idx_dt_user"),
        ]
