from django.contrib import admin
from django.urls import include, path

urlpatterns = [
    path("admin/", admin.site.urls),
    path("api/v1/auth/", include("authapp.urls")),
    path("api/v1/profile/", include("profileapp.urls")),
]
