"""
clubsapp models (clubs & club_sports) aligned with project_flow.txt and db.sql.
"""

from django.db import models

from profileapp.models import Sport


class Club(models.Model):
    class Source(models.TextChoices):
        PDF = "pdf", "PDF List"
        XLS = "xls", "XLS File"
        BOTH = "both", "PDF & XLS"
        MANUAL = "manual", "Manual (Admin)"

    slug = models.SlugField(max_length=160, unique=True)
    name = models.CharField(max_length=180)
    city = models.CharField(max_length=100)
    canton = models.CharField(max_length=60)
    address = models.CharField(max_length=255, blank=True, default="")
    postal_code = models.CharField(max_length=20, blank=True, default="")
    latitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    longitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    phone = models.CharField(max_length=40, blank=True, default="")
    website = models.URLField(max_length=500, blank=True, default="")
    source = models.CharField(max_length=10, choices=Source.choices, default=Source.MANUAL)
    notes = models.TextField(blank=True, default="")
    is_active = models.BooleanField(default=True)
    sports = models.ManyToManyField(Sport, through="ClubSport", related_name="clubs")
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "clubs"
        ordering = ["canton", "city", "name"]
        indexes = [
            models.Index(fields=["city", "canton"], name="idx_clubs_city_canton"),
            models.Index(fields=["is_active"], name="idx_clubs_active"),
        ]

    def __str__(self) -> str:
        return f"{self.name} ({self.city}, {self.canton})"


class ClubSport(models.Model):
    club = models.ForeignKey(Club, on_delete=models.CASCADE, related_name="club_sports")
    sport = models.ForeignKey(Sport, on_delete=models.PROTECT, related_name="club_sports")
    courts_count = models.PositiveSmallIntegerField(null=True, blank=True)

    class Meta:
        db_table = "club_sports"
        constraints = [
            models.UniqueConstraint(fields=["club", "sport"], name="uq_club_sport"),
        ]

    def __str__(self) -> str:
        count = f" ({self.courts_count} courts)" if self.courts_count is not None else ""
        return f"{self.club.name} — {self.sport.code}{count}"
