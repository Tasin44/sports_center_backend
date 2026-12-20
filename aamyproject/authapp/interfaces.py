"""
authapp Protocols / Interfaces (DIP + ISP).
Services depend only on these small, focused abstractions.
"""


'''
repositories.py, interfaces.py, services.py — এই ৩টা ফাইল কেন দরকার?

তোমার instructions.txt অনুযায়ী প্রজেক্টটা Layered Architecture + SOLID ফলো করছে। সহজ ভাষায় প্রতিটার কাজ হলো:


------repositories.py (শুধু ডেটাবেস কোয়েরি):
  
এখানে কোনো বিজনেস লজিক নেই, শুধু Django ORM-এর কোয়েরি (filter, get, create, select_for_update)।

কেন দরকার? সব DB কোয়েরি এক জায়গায় থাকলে পরে কোয়েরি অপ্টিমাইজ করা (prefetch_related ইত্যাদি) বা ডেটাবেস চেঞ্জ করা খুব সহজ হয়।


------interfaces.py (চুক্তি / Contract - Protocol):

এখানে শুধু মেথডের নাম আর প্যারামিটার লেখা আছে, ভেতরে কোনো কোড নেই (যেমন: UserRepositoryProtocol, OtpRepositoryProtocol)।

কেন দরকার? services.py সরাসরি DjangoUserRepository-এর ওপর নির্ভর না করে এই ইন্টারফেসের ওপর নির্ভর করে (Dependency Inversion)। এর বড় সুবিধা হলো ইউনিট টেস্ট করার সময় আসল ডেটাবেস বা আসল ইমেইল ছাড়াই নকল (Fake/Mock) রিপোজিটরি ঢুকিয়ে দ্রুত টেস্ট করা যায়।


----services.py (আসল বিজনেস লজিক):
  
সাইনআপ, লগইন, OTP জেনারেট/ভেরিফাই, ২ মিনিট কুলডাউন চেক, ৫ বার ভুল অ্যাটেম্পট চেক, পাসওয়ার্ড রিসেট, transaction.atomic()—সব আসল নিয়মকানুন এখানে লেখা।
  
কেন দরকার? views.py যাতে একদম হালকা ও পরিষ্কার থাকে। views.py শুধু HTTP রিকোয়েস্ট নেয় → Serializer দিয়ে ভ্যালিডেট করে → services.py কল করে → রেসপন্স পাঠায়।

  
এক লাইনে পুরো ফ্লো:
views.py (HTTP নেয়) → services.py (বিজনেস লজিক চালায়, interfaces.py মেনে) → repositories.py (DB কোয়েরি করে) → models.py (ডেটাবেস টেবিল)।
'''

from datetime import datetime
from typing import Protocol, Sequence

from authapp.models import EmailOTP, PolicyDocument, User, UserPolicyAcceptance


class UserRepositoryProtocol(Protocol):
    def get_by_id(self, obj_id: int) -> User | None: ...
    def get_by_email(self, email: str) -> User | None: ...
    def exists_by_email(self, email: str) -> bool: ...
    def exists_by_username(self, username: str) -> bool: ...
    def create_user(self, *, email: str, password: str, **extra_fields) -> User: ...
    def save(self, instance: User, update_fields: list[str] | None = None) -> User: ...


class OtpRepositoryProtocol(Protocol):
    def get_latest_for_user(self, user: User, purpose: str) -> EmailOTP | None: ...
    def get_latest_active_for_update(self, user: User, purpose: str) -> EmailOTP | None: ...
    def invalidate_previous(self, user: User, purpose: str, consumed_at: datetime) -> None: ...
    def create(self, **kwargs) -> EmailOTP: ...
    def save(self, instance: EmailOTP, update_fields: list[str] | None = None) -> EmailOTP: ...


class PolicyRepositoryProtocol(Protocol):
    def get_current_policies(self) -> Sequence[PolicyDocument]: ...
    def get_by_ids(self, ids: Sequence[int]) -> Sequence[PolicyDocument]: ...
    def get_accepted_policy_ids(self, user: User, policy_ids: Sequence[int]) -> set[int]: ...
    def record_acceptance(
        self,
        *,
        user: User,
        policy: PolicyDocument,
        language: str,
        ip_address: str | None,
    ) -> UserPolicyAcceptance: ...


class TokenIssuerProtocol(Protocol):
    def issue_tokens(self, user: User) -> dict[str, str]: ...
    def revoke_refresh_token(self, refresh_token: str) -> None: ...


