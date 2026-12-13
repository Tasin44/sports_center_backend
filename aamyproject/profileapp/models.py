"""
profileapp models aligned with db.sql (sports, sport_rating_config, user_profiles,
user_settings, user_sports, sport_questions, question_options, user_sport_answers, user_blocks).
"""

from decimal import Decimal
from django.conf import settings
from django.core.validators import MaxValueValidator, MinValueValidator
from django.db import models


class Sport(models.Model):
    class ScoringUnit(models.TextChoices):
        GAMES = "games", "Games"
        POINTS = "points", "Points"

    code = models.CharField(max_length=20, unique=True)
    name = models.CharField(max_length=50)
    allows_solo = models.BooleanField(default=True)
    allows_duo = models.BooleanField(default=True)
    scoring_unit = models.CharField(max_length=10, choices=ScoringUnit.choices)
    is_active = models.BooleanField(default=True)

    class Meta:
        db_table = "sports"
        ordering = ["id"]

    def __str__(self) -> str:
        return self.name


class SportRatingConfig(models.Model):
    sport = models.OneToOneField(
        Sport, on_delete=models.CASCADE, primary_key=True, related_name="rating_config"
    )
    p_scale = models.DecimalField(max_digits=5, decimal_places=3, default=Decimal("1.500"))
    margin_coefficient = models.DecimalField(max_digits=4, decimal_places=3, default=Decimal("0.200"))
    margin_max = models.DecimalField(max_digits=4, decimal_places=3, default=Decimal("1.200"))
    k_new = models.DecimalField(max_digits=4, decimal_places=3, default=Decimal("0.600"))
    k_mid = models.DecimalField(max_digits=4, decimal_places=3, default=Decimal("0.400"))
    k_established = models.DecimalField(max_digits=4, decimal_places=3, default=Decimal("0.200"))
    k_new_max_matches = models.PositiveSmallIntegerField(default=2)
    k_mid_max_matches = models.PositiveSmallIntegerField(default=9)
    r_window_days = models.PositiveSmallIntegerField(default=30)
    r_full = models.DecimalField(max_digits=3, decimal_places=2, default=Decimal("1.00"))
    r_mid = models.DecimalField(max_digits=3, decimal_places=2, default=Decimal("0.50"))
    r_late = models.DecimalField(max_digits=3, decimal_places=2, default=Decimal("0.25"))
    r_full_max_matches = models.PositiveSmallIntegerField(default=2)
    r_mid_max_matches = models.PositiveSmallIntegerField(default=5)
    provisional_matches = models.PositiveSmallIntegerField(default=3)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "sport_rating_config"


class UserProfile(models.Model):
    class MainGoal(models.TextChoices):
        LEARN = "learn", "Learn"
        PLAY_FOR_FUN = "play_for_fun", "Play for fun"
        IMPROVE = "improve", "Improve"
        COMPETE = "compete", "Compete"
        STAY_FIT = "stay_fit", "Stay fit"

    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        primary_key=True,
        related_name="profile",
    )
    location_label = models.CharField(max_length=255, null=True, blank=True)
    map_place_id = models.CharField(max_length=255, null=True, blank=True)
    latitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    longitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    main_goal = models.CharField(
        max_length=20, choices=MainGoal.choices, null=True, blank=True
    )
    reliability_percent = models.DecimalField(
        max_digits=5, decimal_places=2, null=True, blank=True
    )
    reliability_counted_matches = models.PositiveSmallIntegerField(default=0)
    reliability_updated_at = models.DateTimeField(null=True, blank=True)
    profile_completed_at = models.DateTimeField(null=True, blank=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "user_profiles"

    @property
    def is_new_player(self) -> bool:
        return self.reliability_counted_matches < 5

    @property
    def reliability_color(self) -> str:
        if self.is_new_player or self.reliability_percent is None:
            return "neutral"
        if self.reliability_percent >= Decimal("90"):
            return "green"
        if self.reliability_percent >= Decimal("70"):
            return "orange"
        return "red"


class UserSettings(models.Model):
    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        primary_key=True,
        related_name="settings",
    )
    auto_level_post_enabled = models.BooleanField(default=True)
    biometric_enabled = models.BooleanField(default=False)
    share_location = models.BooleanField(default=True)
    notify_push = models.BooleanField(default=True)
    notify_email = models.BooleanField(default=True)
    notify_nearby_games = models.BooleanField(default=True)
    notify_chat = models.BooleanField(default=True)
    search_radius_km = models.PositiveSmallIntegerField(default=20)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "user_settings"


class UserSport(models.Model):
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="user_sports"
    )
    sport = models.ForeignKey(Sport, on_delete=models.PROTECT, related_name="user_sports")
    level = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        default=Decimal("1.000000"),
        validators=[MinValueValidator(Decimal("1")), MaxValueValidator(Decimal("10"))],
    )
    initial_level = models.DecimalField(
        max_digits=10, decimal_places=6, null=True, blank=True
    )
    rated_matches_count = models.PositiveIntegerField(default=0)
    wins_count = models.PositiveIntegerField(default=0)
    losses_count = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "user_sports"
        constraints = [
            models.UniqueConstraint(fields=["user", "sport"], name="uq_user_sport"),
        ]
        indexes = [
            models.Index(fields=["sport", "level"], name="idx_us_sport_level"),
        ]

    @property
    def is_provisional(self) -> bool:
        return self.rated_matches_count < 3

    @property
    def display_level(self) -> str:
        return f"{self.level:.2f}"


class SportQuestion(models.Model):
    class Section(models.TextChoices):
        EXPERIENCE = "experience", "Experience & Frequency"
        SKILLS = "skills", "Skills Assessment"
        GOALS = "goals", "Goals"

    sport = models.ForeignKey(Sport, on_delete=models.CASCADE, related_name="questions")
    section = models.CharField(max_length=20, choices=Section.choices)
    code = models.CharField(max_length=50)
    text_key = models.CharField(max_length=100)
    display_order = models.PositiveSmallIntegerField(default=0)
    is_active = models.BooleanField(default=True)

    class Meta:
        db_table = "sport_questions"
        ordering = ["display_order", "id"]
        constraints = [
            models.UniqueConstraint(fields=["sport", "code"], name="uq_sport_question_code"),
        ]


class QuestionOption(models.Model):
    question = models.ForeignKey(
        SportQuestion, on_delete=models.CASCADE, related_name="options"
    )
    text_key = models.CharField(max_length=100)
    score_value = models.DecimalField(max_digits=5, decimal_places=2, default=Decimal("0.00"))
    display_order = models.PositiveSmallIntegerField(default=0)

    class Meta:
        db_table = "question_options"
        ordering = ["display_order", "id"]


class UserSportAnswer(models.Model):
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="sport_answers"
    )
    question = models.ForeignKey(SportQuestion, on_delete=models.PROTECT)
    option = models.ForeignKey(QuestionOption, on_delete=models.PROTECT)
    answered_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "user_sport_answers"
        constraints = [
            models.UniqueConstraint(fields=["user", "question"], name="uq_user_question_answer"),
        ]


class UserBlock(models.Model):
    blocker = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="blocking"
    )
    blocked = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="blocked_by"
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "user_blocks"
        constraints = [
            models.UniqueConstraint(fields=["blocker", "blocked"], name="uq_user_block"),
        ]
        indexes = [
            models.Index(fields=["blocked"], name="idx_ub_blocked"),
        ]
