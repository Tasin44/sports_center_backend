"""
Idempotent seed command for sports, rating configs, onboarding questionnaire,
and initial v1.0 Privacy Policy & Terms of Service.
"""

from decimal import Decimal
from django.core.management.base import BaseCommand
from django.db import transaction
from django.utils import timezone

from authapp.models import PolicyDocument, PolicyDocumentTranslation
from profileapp.models import QuestionOption, Sport, SportQuestion, SportRatingConfig


SPORTS_SEED = [
    ("padel", "Padel", False, True, Sport.ScoringUnit.GAMES),
    ("tennis", "Tennis", True, True, Sport.ScoringUnit.GAMES),
    ("badminton", "Badminton", True, True, Sport.ScoringUnit.POINTS),
    ("squash", "Squash", True, False, Sport.ScoringUnit.POINTS),
]

# 12 onboarding questions from details.txt Part 8 with initial score weights (1.00 - 10.00)
QUESTIONS_SEED = [
    (
        "experience",
        "years_playing",
        "q.years_playing",
        [
            ("opt.years.beginner", Decimal("1.50")),
            ("opt.years.lt_1", Decimal("2.50")),
            ("opt.years.1_2", Decimal("4.00")),
            ("opt.years.3_5", Decimal("6.00")),
            ("opt.years.gt_5", Decimal("8.00")),
        ],
    ),
    (
        "experience",
        "play_frequency",
        "q.play_frequency",
        [
            ("opt.freq.few_year", Decimal("1.50")),
            ("opt.freq.1_2_month", Decimal("3.00")),
            ("opt.freq.once_week", Decimal("4.50")),
            ("opt.freq.2_3_week", Decimal("6.50")),
            ("opt.freq.gt_3_week", Decimal("8.50")),
        ],
    ),
    (
        "experience",
        "coached",
        "q.coached",
        [
            ("opt.coached.regularly", Decimal("7.00")),
            ("opt.coached.few_sessions", Decimal("4.50")),
            ("opt.coached.no", Decimal("2.50")),
        ],
    ),
    (
        "experience",
        "tournaments",
        "q.tournaments",
        [
            ("opt.tourn.regularly", Decimal("8.50")),
            ("opt.tourn.occasionally", Decimal("5.50")),
            ("opt.tourn.never", Decimal("2.50")),
        ],
    ),
    (
        "experience",
        "self_rating",
        "q.self_rating",
        [
            ("opt.self.beginner", Decimal("1.50")),
            ("opt.self.intermediate", Decimal("4.00")),
            ("opt.self.advanced", Decimal("6.50")),
            ("opt.self.competitive", Decimal("8.00")),
            ("opt.self.expert", Decimal("9.50")),
        ],
    ),
    (
        "skills",
        "key_shots",
        "q.key_shots",
        [
            ("opt.yes", Decimal("7.00")),
            ("opt.sometimes", Decimal("4.50")),
            ("opt.no", Decimal("2.00")),
        ],
    ),
    (
        "skills",
        "vary_shots",
        "q.vary_shots",
        [
            ("opt.always", Decimal("8.00")),
            ("opt.often", Decimal("6.00")),
            ("opt.sometimes", Decimal("4.00")),
            ("opt.rarely", Decimal("2.00")),
        ],
    ),
    (
        "skills",
        "movement_positioning",
        "q.movement_positioning",
        [
            ("opt.excellent", Decimal("8.50")),
            ("opt.good", Decimal("6.00")),
            ("opt.fair", Decimal("4.00")),
            ("opt.needs_improvement", Decimal("2.00")),
        ],
    ),
    (
        "skills",
        "build_rallies",
        "q.build_rallies",
        [
            ("opt.yes", Decimal("7.00")),
            ("opt.sometimes", Decimal("4.50")),
            ("opt.no", Decimal("2.00")),
        ],
    ),
    (
        "skills",
        "sustain_long_rallies",
        "q.sustain_long_rallies",
        [
            ("opt.always", Decimal("8.00")),
            ("opt.often", Decimal("6.00")),
            ("opt.sometimes", Decimal("4.00")),
            ("opt.rarely", Decimal("2.00")),
        ],
    ),
    (
        "skills",
        "consecutive_matches",
        "q.consecutive_matches",
        [
            ("opt.yes", Decimal("7.00")),
            ("opt.partially", Decimal("4.50")),
            ("opt.no", Decimal("2.00")),
        ],
    ),
    (
        "goals",
        "main_goal",
        "q.main_goal",
        [
            ("opt.goal.learn", Decimal("0.00")),
            ("opt.goal.play_for_fun", Decimal("0.00")),
            ("opt.goal.improve", Decimal("0.00")),
            ("opt.goal.compete", Decimal("0.00")),
            ("opt.goal.stay_fit", Decimal("0.00")),
        ],
    ),
]


class Command(BaseCommand):
    help = "Seed initial sports, rating configs, onboarding questionnaire, and v1.0 policies."

    @transaction.atomic
    def handle(self, *args, **options):
        for code, name, allows_solo, allows_duo, unit in SPORTS_SEED:
            sport, _ = Sport.objects.update_or_create(
                code=code,
                defaults={
                    "name": name,
                    "allows_solo": allows_solo,
                    "allows_duo": allows_duo,
                    "scoring_unit": unit,
                    "is_active": True,
                },
            )
            SportRatingConfig.objects.get_or_create(sport=sport)

            for order_idx, (section, q_code, text_key, opts) in enumerate(QUESTIONS_SEED, start=1):
                question, _ = SportQuestion.objects.update_or_create(
                    sport=sport,
                    code=q_code,
                    defaults={
                        "section": section,
                        "text_key": text_key,
                        "display_order": order_idx,
                        "is_active": True,
                    },
                )
                for opt_idx, (opt_key, score_val) in enumerate(opts, start=1):
                    QuestionOption.objects.update_or_create(
                        question=question,
                        text_key=opt_key,
                        defaults={"score_value": score_val, "display_order": opt_idx},
                    )

        # Seed default v1.0 policies (placeholder until Nadia provides final legal texts)
        for doc_type, fr_text, en_text in [
            (
                PolicyDocument.DocType.PRIVACY_POLICY,
                "Politique de confidentialité Padelink v1.0 (brouillon).",
                "Padelink Privacy Policy v1.0 (placeholder).",
            ),
            (
                PolicyDocument.DocType.TERMS_OF_SERVICE,
                "Conditions d'utilisation Padelink v1.0 (brouillon).",
                "Padelink Terms of Service v1.0 (placeholder).",
            ),
        ]:
            doc, _ = PolicyDocument.objects.get_or_create(
                doc_type=doc_type,
                version="1.0",
                defaults={"is_current": True, "published_at": timezone.now()},
            )
            PolicyDocumentTranslation.objects.update_or_create(
                document=doc, language="fr", defaults={"content_body": fr_text}
            )
            PolicyDocumentTranslation.objects.update_or_create(
                document=doc, language="en", defaults={"content_body": en_text}
            )

        self.stdout.write(self.style.SUCCESS("Initial sports, questionnaire, and v1.0 policies seeded."))
