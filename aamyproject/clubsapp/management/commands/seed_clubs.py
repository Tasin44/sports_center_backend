"""
Idempotent management command to seed/update clubs from clubs_merged.csv.

Usage:
    python manage.py seed_clubs
    python manage.py seed_clubs --csv /path/to/clubs_merged.csv
"""

import csv
from decimal import Decimal, InvalidOperation
from pathlib import Path

from django.conf import settings
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction

from clubsapp.models import Club, ClubSport
from profileapp.models import Sport

COURT_COLUMN_MAP = {
    "padel": "padel_courts",
    "tennis": "tennis_courts",
    "badminton": "badminton_courts",
    "squash": "squash_courts",
}


def _parse_decimal(raw: str) -> Decimal | None:
    raw = (raw or "").strip()
    if not raw:
        return None
    try:
        return Decimal(raw)
    except InvalidOperation:
        return None


def _parse_int(raw: str) -> int | None:
    raw = (raw or "").strip()
    if not raw:
        return None
    try:
        return int(float(raw))
    except ValueError:
        return None


def _parse_bool(raw: str, default: bool = True) -> bool:
    raw = (raw or "").strip().lower()
    if not raw:
        return default
    return raw in ("true", "1", "yes", "y")


class Command(BaseCommand):
    help = "Idempotently seed or update clubs and club_sports from clubs_merged.csv."

    def add_arguments(self, parser):
        default_csv = Path(settings.BASE_DIR).parent / "clubs_merged.csv"
        parser.add_argument(
            "--csv",
            type=str,
            default=str(default_csv),
            help="Path to the clubs CSV file (defaults to <repo_root>/clubs_merged.csv).",
        )

    @transaction.atomic
    def handle(self, *args, **options):
        csv_path = Path(options["csv"])
        if not csv_path.exists():
            raise CommandError(f"CSV file not found: {csv_path}")

        sports_by_code = {s.code.lower(): s for s in Sport.objects.all()}
        if not sports_by_code:
            raise CommandError(
                "No sports found in database. Run 'python manage.py seed_initial_data' first."
            )

        created_count = 0
        updated_count = 0
        links_count = 0

        with csv_path.open(encoding="utf-8-sig", newline="") as f:
            reader = csv.DictReader(f)
            for row in reader:
                slug = (row.get("slug") or "").strip()
                name = (row.get("name") or "").strip()
                if not slug or not name:
                    continue

                defaults = {
                    "name": name,
                    "city": (row.get("city") or "").strip(),
                    "canton": (row.get("canton") or "").strip(),
                    "address": (row.get("address") or "").strip(),
                    "postal_code": (row.get("postal_code") or "").strip(),
                    "latitude": _parse_decimal(row.get("latitude", "")),
                    "longitude": _parse_decimal(row.get("longitude", "")),
                    "phone": (row.get("phone") or "").strip(),
                    "website": (row.get("website") or "").strip(),
                    "source": (row.get("source") or Club.Source.MANUAL).strip().lower(),
                    "notes": (row.get("notes") or "").strip(),
                    "is_active": _parse_bool(row.get("is_active", "true")),
                }

                club, created = Club.objects.update_or_create(slug=slug, defaults=defaults)
                if created:
                    created_count += 1
                else:
                    updated_count += 1

                raw_sports = (row.get("sports") or "").strip()
                sport_codes = [c.strip().lower() for c in raw_sports.split(",") if c.strip()]
                for code in sport_codes:
                    sport = sports_by_code.get(code)
                    if sport is None:
                        self.stdout.write(
                            self.style.WARNING(f"Unknown sport code '{code}' for club '{name}' — skipped.")
                        )
                        continue
                    courts_col = COURT_COLUMN_MAP.get(code)
                    courts_count = _parse_int(row.get(courts_col, "")) if courts_col else None
                    ClubSport.objects.update_or_create(
                        club=club,
                        sport=sport,
                        defaults={"courts_count": courts_count},
                    )
                    links_count += 1

        self.stdout.write(
            self.style.SUCCESS(
                f"seed_clubs done: created={created_count}, updated={updated_count}, "
                f"club_sport_links={links_count}, total_clubs={Club.objects.count()}."
            )
        )
