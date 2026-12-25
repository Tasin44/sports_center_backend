from django.contrib import admin

from clubsapp.models import Club, ClubSport


class ClubSportInline(admin.TabularInline):
    model = ClubSport
    extra = 1


@admin.register(Club)
class ClubAdmin(admin.ModelAdmin):
    list_display = (
        "name",
        "city",
        "canton",
        "sports_list",
        "phone",
        "source",
        "is_active",
    )
    list_filter = ("canton", "source", "is_active", "club_sports__sport")
    search_fields = ("name", "city", "canton", "address", "phone")
    prepopulated_fields = {"slug": ("name",)}
    inlines = [ClubSportInline]

    @admin.display(description="Sports")
    def sports_list(self, obj: Club) -> str:
        return ", ".join(cs.sport.name for cs in obj.club_sports.select_related("sport").all())


@admin.register(ClubSport)
class ClubSportAdmin(admin.ModelAdmin):
    list_display = ("club", "sport", "courts_count")
    list_filter = ("sport",)
    search_fields = ("club__name", "club__city")
