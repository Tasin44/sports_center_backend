"""
profileapp Serializers (Input validation & output representation ONLY).
"""

import json
from rest_framework import serializers

from authapp.models import LANGUAGE_CHOICES, User
from authapp.serializers import UserSummarySerializer
from profileapp.models import (
    QuestionOption,
    Sport,
    SportQuestion,
    UserBlock,
    UserProfile,
    UserSettings,
    UserSport,
)


class QuestionOptionSerializer(serializers.ModelSerializer):
    class Meta:
        model = QuestionOption
        fields = ["id", "text_key", "display_order"]


class SportQuestionSerializer(serializers.ModelSerializer):
    options = QuestionOptionSerializer(many=True, read_only=True)

    class Meta:
        model = SportQuestion
        fields = ["id", "section", "code", "text_key", "display_order", "options"]


class SportWithQuestionsSerializer(serializers.ModelSerializer):
    questions = SportQuestionSerializer(many=True, read_only=True)

    class Meta:
        model = Sport
        fields = ["id", "code", "name", "allows_solo", "allows_duo", "scoring_unit", "questions"]


class AnswerInputSerializer(serializers.Serializer):
    question_id = serializers.IntegerField(min_value=1)
    option_id = serializers.IntegerField(min_value=1)


class ProfileSetupSerializer(serializers.Serializer):
    # location_label = serializers.CharField(max_length=255)
    # map_place_id = serializers.CharField(max_length=255, required=False, allow_blank=True, allow_null=True)
    # latitude = serializers.DecimalField(max_digits=9, decimal_places=6, min_value=-90, max_value=90)
    # longitude = serializers.DecimalField(max_digits=9, decimal_places=6, min_value=-180, max_value=180)
    # main_goal = serializers.ChoiceField(
    #     choices=UserProfile.MainGoal.choices, required=False, allow_null=True
    # )
    sport_codes = serializers.ListField(
        child=serializers.CharField(max_length=20), allow_empty=False
    )
    answers = AnswerInputSerializer(many=True, required=False, default=list)


class ProfileUpdateSerializer(serializers.Serializer):
    full_name = serializers.CharField(max_length=100, required=False)
    username = serializers.CharField(max_length=30, required=False, allow_blank=False)
    # phone = serializers.CharField(max_length=30, required=False, allow_blank=True, allow_null=True)
    date_of_birth = serializers.DateField(required=False, allow_null=True)
    gender = serializers.ChoiceField(choices=User.Gender.choices, required=False, allow_null=True)
    profile_image = serializers.FileField(required=False, allow_null=True)
    profile_image_url = serializers.URLField(max_length=500, required=False, allow_blank=True, allow_null=True)
    language = serializers.ChoiceField(choices=LANGUAGE_CHOICES, required=False)
    location_label = serializers.CharField(max_length=255, required=False)
    map_place_id = serializers.CharField(max_length=255, required=False, allow_blank=True, allow_null=True)
    latitude = serializers.DecimalField(
        max_digits=9, decimal_places=6, min_value=-90, max_value=90, required=False
    )
    longitude = serializers.DecimalField(
        max_digits=9, decimal_places=6, min_value=-180, max_value=180, required=False
    )
    main_goal = serializers.ChoiceField(
        choices=UserProfile.MainGoal.choices, required=False, allow_null=True
    )
    sport_codes = serializers.ListField(
        child=serializers.CharField(max_length=20), required=False
    )
    answers = AnswerInputSerializer(many=True, required=False)

    def to_internal_value(self, data):
        # Support JSON-encoded strings for list/nested fields in multipart/form-data
        mutable = data.copy() if hasattr(data, "copy") else dict(data)
        if hasattr(mutable, "dict"):
            parsed = {}
            for key in mutable.keys():
                if key == "sport_codes":
                    values = mutable.getlist(key)
                    if len(values) == 1 and isinstance(values[0], str) and values[0].strip().startswith("["):
                        try:
                            parsed[key] = json.loads(values[0])
                        except json.JSONDecodeError:
                            parsed[key] = values
                    else:
                        parsed[key] = values
                elif key == "answers":
                    raw = mutable.get(key)
                    if isinstance(raw, str) and raw.strip():
                        try:
                            parsed[key] = json.loads(raw)
                        except json.JSONDecodeError:
                            parsed[key] = raw
                    else:
                        parsed[key] = raw
                else:
                    parsed[key] = mutable.get(key)
            return super().to_internal_value(parsed)
        return super().to_internal_value(mutable)

    def validate_profile_image(self, value):
        if value is None:
            return value
        allowed_ext = (".jpg", ".jpeg", ".png", ".webp")
        if not value.name.lower().endswith(allowed_ext):
            raise serializers.ValidationError("Only .jpg, .jpeg, .png, and .webp images are allowed.")
        if value.size > 5 * 1024 * 1024:
            raise serializers.ValidationError("Profile image must be 5 MB or smaller.")
        return value


class UserSportSerializer(serializers.ModelSerializer):
    sport_code = serializers.CharField(source="sport.code", read_only=True)
    sport_name = serializers.CharField(source="sport.name", read_only=True)
    display_level = serializers.CharField(read_only=True)
    is_provisional = serializers.BooleanField(read_only=True)

    class Meta:
        model = UserSport
        fields = [
            "sport_code",
            "sport_name",
            "level",
            "display_level",
            "initial_level",
            "rated_matches_count",
            "wins_count",
            "losses_count",
            "is_provisional",
        ]


class UserProfileSerializer(serializers.ModelSerializer):
    is_new_player = serializers.BooleanField(read_only=True)
    reliability_color = serializers.CharField(read_only=True)

    class Meta:
        model = UserProfile
        fields = [
            "location_label",
            "map_place_id",
            "latitude",
            "longitude",
            "main_goal",
            "reliability_percent",
            "reliability_counted_matches",
            "is_new_player",
            "reliability_color",
            "profile_completed_at",
        ]


class UserSettingsSerializer(serializers.ModelSerializer):
    language = serializers.ChoiceField(choices=LANGUAGE_CHOICES, required=False)

    class Meta:
        model = UserSettings
        fields = [
            "language",
            "auto_level_post_enabled",
            "biometric_enabled",
            "share_location",
            "notify_push",
            "notify_email",
            "notify_nearby_games",
            "notify_chat",
            "search_radius_km",
        ]

    def to_representation(self, instance: UserSettings):
        rep = super().to_representation(instance)
        rep["language"] = instance.user.language
        return rep


class PublicPlayerSerializer(serializers.ModelSerializer):
    sports = UserSportSerializer(source="user_sports", many=True, read_only=True)
    reliability = serializers.SerializerMethodField()
    profile_image_url = serializers.SerializerMethodField()

    class Meta:
        model = User
        fields = [
            "public_id",
            "username",
            "full_name",
            "profile_image_url",
            "sports",
            "reliability",
        ]

    def get_profile_image_url(self, obj: User) -> str | None:
        if obj.profile_image:
            request = self.context.get("request")
            return request.build_absolute_uri(obj.profile_image.url) if request else obj.profile_image.url
        return obj.profile_image_url

    def get_reliability(self, obj: User):
        profile = getattr(obj, "profile", None)
        if profile is None:
            return {"is_new_player": True, "percent": None, "color": "neutral"}
        return {
            "is_new_player": profile.is_new_player,
            "percent": None if profile.is_new_player else profile.reliability_percent,
            "color": profile.reliability_color,
        }


class BlockUserInputSerializer(serializers.Serializer):
    target_public_id = serializers.UUIDField()


class BlockedUserSerializer(serializers.ModelSerializer):
    public_id = serializers.UUIDField(source="blocked.public_id", read_only=True)
    full_name = serializers.CharField(source="blocked.full_name", read_only=True)
    username = serializers.CharField(source="blocked.username", read_only=True)
    profile_image_url = serializers.URLField(source="blocked.profile_image_url", read_only=True)

    class Meta:
        model = UserBlock
        fields = ["public_id", "full_name", "username", "profile_image_url", "created_at"]


def serialize_full_profile(bundle: dict, request=None) -> dict:
    return {
        "user": UserSummarySerializer(bundle["user"], context={"request": request}).data,
        "profile": UserProfileSerializer(bundle["profile"]).data,
        "sports": UserSportSerializer(bundle["sports"], many=True).data,
        "settings": UserSettingsSerializer(bundle["settings"]).data,
    }
