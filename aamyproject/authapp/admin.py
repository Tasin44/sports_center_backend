from django.contrib import admin
from authapp.models import (
    DeviceToken,
    EmailOTP,
    PolicyDocument,
    PolicyDocumentTranslation,
    User,
    UserPolicyAcceptance,
)


@admin.register(User)
class UserAdmin(admin.ModelAdmin):
    list_display = ("email", "full_name", "role", "status", "language", "email_verified_at", "created_at")
    list_filter = ("role", "status", "language")
    search_fields = ("email", "full_name", "username")


admin.site.register(EmailOTP)
admin.site.register(PolicyDocument)
admin.site.register(PolicyDocumentTranslation)
admin.site.register(UserPolicyAcceptance)
admin.site.register(DeviceToken)
