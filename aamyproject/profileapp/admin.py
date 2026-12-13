from django.contrib import admin
from profileapp.models import (
    QuestionOption,
    Sport,
    SportQuestion,
    SportRatingConfig,
    UserBlock,
    UserProfile,
    UserSettings,
    UserSport,
    UserSportAnswer,
)

admin.site.register(Sport)
admin.site.register(SportRatingConfig)
admin.site.register(UserProfile)
admin.site.register(UserSettings)
admin.site.register(UserSport)
admin.site.register(SportQuestion)
admin.site.register(QuestionOption)
admin.site.register(UserSportAnswer)
admin.site.register(UserBlock)
