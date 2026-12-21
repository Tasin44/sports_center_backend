"""
profileapp Thin Views (Presentation Layer ONLY).
"""

from rest_framework import status
from rest_framework.parsers import FormParser, MultiPartParser
from rest_framework.permissions import IsAuthenticated
from rest_framework.views import APIView

from core.permissions import IsActiveVerifiedUser
from core.responses import success_response
from profileapp.serializers import (
    BlockedUserSerializer,
    BlockUserInputSerializer,
    ProfileSetupSerializer,
    ProfileUpdateSerializer,
    PublicPlayerSerializer,
    SportWithQuestionsSerializer,
    UserSettingsSerializer,
    serialize_full_profile,
)
from profileapp.services import (
    build_block_service,
    build_profile_service,
    build_settings_service,
)


class SportsQuestionnaireView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        service = build_profile_service()
        sports = service.list_sports_with_questions()
        return success_response(
            data={"sports": SportWithQuestionsSerializer(sports, many=True).data},
            message_key="profile.fetched",
            request=request,
            user=request.user,
        )


class ProfileSetupView(APIView):
    permission_classes = [IsActiveVerifiedUser]

    def post(self, request):
        serializer = ProfileSetupSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data

        service = build_profile_service()
        bundle = service.setup_profile(
            user=request.user,
            # location_label=data["location_label"],
            # map_place_id=data.get("map_place_id"),
            # latitude=data["latitude"],
            # longitude=data["longitude"],
            # main_goal=data.get("main_goal"),
            sport_codes=data["sport_codes"],
            answers=data.get("answers", []),
        )
        return success_response(
            data=serialize_full_profile(bundle, request=request),
            message_key="profile.setup.success",
            request=request,
            user=request.user,
            status_code=status.HTTP_200_OK,
        )


class MyProfileView(APIView):
    permission_classes = [IsActiveVerifiedUser]
    parser_classes = [MultiPartParser, FormParser]

    def get(self, request):
        service = build_profile_service()
        bundle = service.get_my_profile(user=request.user)
        return success_response(
            data=serialize_full_profile(bundle, request=request),
            message_key="profile.fetched",
            request=request,
            user=request.user,
        )

    def patch(self, request):
        serializer = ProfileUpdateSerializer(data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)

        service = build_profile_service()
        bundle = service.update_profile(
            user=request.user, payload=serializer.validated_data
        )
        return success_response(
            data=serialize_full_profile(bundle, request=request),
            message_key="profile.updated",
            request=request,
            user=request.user,
        )


class UserSettingsView(APIView):
    permission_classes = [IsActiveVerifiedUser]

    def get(self, request):
        service = build_settings_service()
        user_settings = service.get_settings(user=request.user)
        return success_response(
            data=UserSettingsSerializer(user_settings).data,
            message_key="profile.fetched",
            request=request,
            user=request.user,
        )

    def patch(self, request):
        serializer = UserSettingsSerializer(data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)

        service = build_settings_service()
        user_settings = service.update_settings(
            user=request.user, payload=serializer.validated_data
        )
        return success_response(
            data=UserSettingsSerializer(user_settings).data,
            message_key="profile.settings.updated",
            request=request,
            user=request.user,
        )


class PlayerSearchView(APIView):
    permission_classes = [IsActiveVerifiedUser]

    def get(self, request):
        query = request.query_params.get("q")
        sport_code = request.query_params.get("sport")
        service = build_profile_service()
        players = service.search_players(
            viewer=request.user, query=query, sport_code=sport_code
        )
        return success_response(
            data={"players": PublicPlayerSerializer(players, many=True, context={"request": request}).data},
            message_key="profile.fetched",
            request=request,
            user=request.user,
        )


class PublicPlayerProfileView(APIView):
    permission_classes = [IsActiveVerifiedUser]

    def get(self, request, public_id):
        service = build_profile_service()
        target = service.get_public_profile(
            viewer=request.user, target_public_id=str(public_id)
        )
        return success_response(
            data={"player": PublicPlayerSerializer(target, context={"request": request}).data},
            message_key="profile.fetched",
            request=request,
            user=request.user,
        )


class UserBlockListCreateView(APIView):
    permission_classes = [IsActiveVerifiedUser]

    def get(self, request):
        service = build_block_service()
        blocks = service.list_blocked(blocker=request.user)
        return success_response(
            data={"blocked_users": BlockedUserSerializer(blocks, many=True).data},
            message_key="profile.fetched",
            request=request,
            user=request.user,
        )

    def post(self, request):
        serializer = BlockUserInputSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        service = build_block_service()
        block = service.block_user(
            blocker=request.user,
            target_public_id=str(serializer.validated_data["target_public_id"]),
        )
        return success_response(
            data=BlockedUserSerializer(block).data,
            message_key="profile.block.created",
            request=request,
            user=request.user,
            status_code=status.HTTP_201_CREATED,
        )


class UserUnblockView(APIView):
    permission_classes = [IsActiveVerifiedUser]

    def delete(self, request, public_id):
        service = build_block_service()
        service.unblock_user(blocker=request.user, target_public_id=str(public_id))
        return success_response(
            message_key="profile.block.removed",
            request=request,
            user=request.user,
        )
