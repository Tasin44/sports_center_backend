from django.urls import path

from profileapp.views import (
    MyProfileView,
    PlayerSearchView,
    ProfileSetupView,
    PublicPlayerProfileView,
    SportsQuestionnaireView,
    UserBlockListCreateView,
    UserSettingsView,
    UserUnblockView,
)

app_name = "profileapp"

urlpatterns = [
    path("sports/", SportsQuestionnaireView.as_view(), name="sports-questionnaire"),
    path("setup/", ProfileSetupView.as_view(), name="profile-setup"),
    path("me/", MyProfileView.as_view(), name="my-profile"),
    path("settings/", UserSettingsView.as_view(), name="user-settings"),
    path("search/", PlayerSearchView.as_view(), name="player-search"),
    path("users/<uuid:public_id>/", PublicPlayerProfileView.as_view(), name="public-profile"),
    path("blocks/", UserBlockListCreateView.as_view(), name="block-list-create"),
    path("blocks/<uuid:public_id>/", UserUnblockView.as_view(), name="unblock-user"),
]
