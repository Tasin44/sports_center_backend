# Padelink / AceArena — Flutter Integration Guide (Auth & Profile APIs)

This guide covers all **Authentication (`authapp`)** and **Profile (`profileapp`)** endpoints for Flutter integration.

---

## 1. Base URL & Headers

- **Base URL (Dev / Tunnel):** `https://managing-entity-genuine-bottles.trycloudflare.com`  
  *(Replace with local `http://127.0.0.1:8041` or production domain when deployed.)*
- **Common Headers:**
  - `Accept-Language`: `fr` (default), `en`, `es`, `de`, `it`, `ar` *(backend error & success messages are returned in this language)*
  - `Authorization`: `Bearer <access_token>` *(required on all protected endpoints)*
  - `Content-Type`: `application/json` *(EXCEPT `PATCH /api/v1/profile/me/`, which uses `multipart/form-data`)*

---

## 2. Standard Response Envelope

Every API returns the exact same 5-key JSON structure:

### Success
```json
{
  "success": true,
  "statusCode": 200,
  "message": "Translated message",
  "data": { },
  "timestamp": "2026-12-21T05:50:00.000000+00:00"
}
```

### Error
```json
{
  "success": false,
  "statusCode": 400,
  "message": "Translated error message",
  "data": null,
  "timestamp": "2026-12-21T05:50:00.000000+00:00"
}
```

---

## 3. Recommended App Flow (Flutter)

1. **Before Signup:** Call `GET /api/v1/auth/policies/current/` to show Privacy Policy & Terms links. Checkbox is unchecked by default.
2. **Signup:** Call `POST /api/v1/auth/signup/`. *(In dev mode, `data.otp` is returned in the response for quick testing.)*
3. **Verify Email OTP:** Call `POST /api/v1/auth/verify-otp/` with the 6-digit code.
4. **Login:** Call `POST /api/v1/auth/login/` → save `tokens.access` & `tokens.refresh` in `flutter_secure_storage`.
   - If `data.requires_policy_acceptance == true`: show a blocking modal with `data.pending_policies`, then call `POST /api/v1/auth/policies/accept/`.
5. **Check Profile Setup:** Call `GET /api/v1/profile/me/`.
   - If `data.profile.profile_completed_at == null`: navigate to **Onboarding / Profile Setup** (`GET /api/v1/profile/sports/` → `POST /api/v1/profile/setup/`).
   - Otherwise: navigate to **Home**.
6. **Token Refresh:** On any `401`, call `POST /api/v1/auth/token/refresh/` with `refresh_token` and save the rotated `access` + `refresh` tokens.

---

## 4. Auth APIs (`/api/v1/auth/`)

### 4.1 Get Current Policies
- **Endpoint:** `GET /api/v1/auth/policies/current/`
- **Auth:** Public
- **Response (`200`):**
```json
{
  "success": true,
  "statusCode": 200,
  "message": "Profile retrieved successfully.",
  "data": {
    "policies": [
      {
        "id": 1,
        "doc_type": "privacy_policy",
        "version": "1.0",
        "published_at": "2026-12-13T11:14:00Z",
        "content_url": null,
        "content_body": "Padelink Privacy Policy v1.0 (placeholder)."
      }
    ]
  },
  "timestamp": "2026-12-21T05:50:00+00:00"
}
```

### 4.2 Signup
- **Endpoint:** `POST /api/v1/auth/signup/`
- **Auth:** Public
- **Request Body (`application/json`):**
```json
{
  "full_name": "Alex Federer",
  "date_of_birth": "1995-05-15",
  "gender": "male",
  "username": "alexf",
  "email": "alex@example.com",
  "password": "StrongPassword123!",
  "confirm_password": "StrongPassword123!",
  "language": "en",
  "accept_privacy_policy": true,
  "accept_terms_of_service": true
}
```
- **Notes:**
  - `gender`: `"male"`, `"female"`, or `"other"` (optional)
  - `username`, `date_of_birth`: optional
  - Both `accept_privacy_policy` and `accept_terms_of_service` must be `true`.
- **Response (`201`):**
```json
{
  "success": true,
  "statusCode": 201,
  "message": "Account created. Please verify your email with the 6-digit OTP sent to your inbox.",
  "data": {
    "user": {
      "public_id": "550e8400-e29b-41d4-a716-446655440000",
      "role": "player",
      "username": "alexf",
      "full_name": "Alex Federer",
      "email": "alex@example.com",
      "date_of_birth": "1995-05-15",
      "gender": "male",
      "profile_image_url": null,
      "language": "en",
      "is_email_verified": false,
      "status": "active"
    },
    "otp": "123456"
  },
  "timestamp": "2026-12-21T05:50:00+00:00"
}
```
*(Note: `data.otp` is only present while backend `DEBUG=True`.)*

### 4.3 Verify Email OTP
- **Endpoint:** `POST /api/v1/auth/verify-otp/`
- **Auth:** Public
- **Request Body:**
```json
{
  "email": "alex@example.com",
  "otp": "123456"
}
```
- **Response (`200`):** Returns `data.user` with `"is_email_verified": true`.
- **Errors:** `400` (invalid, expired after 24h, or max 5 attempts reached).

### 4.4 Resend Email OTP
- **Endpoint:** `POST /api/v1/auth/resend-otp/`
- **Auth:** Public
- **Request Body:**
```json
{
  "email": "alex@example.com"
}
```
- **Response (`200`):** New 6-digit OTP sent.
- **Errors:** `429` if requested again within **2 minutes** (`data.retry_after_seconds` gives remaining seconds for countdown timer).

### 4.5 Login
- **Endpoint:** `POST /api/v1/auth/login/`
- **Auth:** Public
- **Request Body:**
```json
{
  "email": "alex@example.com",
  "password": "StrongPassword123!"
}
```
- **Response (`200`):**
```json
{
  "success": true,
  "statusCode": 200,
  "message": "Logged in successfully.",
  "data": {
    "user": {
      "public_id": "550e8400-e29b-41d4-a716-446655440000",
      "role": "player",
      "username": "alexf",
      "full_name": "Alex Federer",
      "email": "alex@example.com",
      "date_of_birth": "1995-05-15",
      "gender": "male",
      "profile_image_url": null,
      "language": "en",
      "is_email_verified": true,
      "status": "active"
    },
    "tokens": {
      "access": "<jwt_access_token>",
      "refresh": "<jwt_refresh_token>"
    },
    "requires_policy_acceptance": false,
    "pending_policies": []
  },
  "timestamp": "2026-12-21T05:50:00+00:00"
}
```
- **Errors:** `401` (wrong password/email), `403` (email not verified / account suspended / deleted).

### 4.6 Refresh Token
- **Endpoint:** `POST /api/v1/auth/token/refresh/`
- **Auth:** Public
- **Request Body:** `{ "refresh": "<jwt_refresh_token>" }`
- **Response (`200`):** `{ "access": "<new_access>", "refresh": "<new_refresh>" }`

### 4.7 Logout
- **Endpoint:** `POST /api/v1/auth/logout/`
- **Auth:** Bearer Token
- **Request Body:** `{ "refresh": "<jwt_refresh_token>" }`
- **Response (`200`):** Blacklists the refresh token. Clear local storage on Flutter.

### 4.8 Forgot Password
- **Endpoint:** `POST /api/v1/auth/forgot-password/`
- **Auth:** Public
- **Request Body:** `{ "email": "alex@example.com" }`
- **Response (`200`):** Always returns `200` (security: does not reveal whether email exists). Sends 6-digit OTP if account exists.

### 4.9 Reset Password
- **Endpoint:** `POST /api/v1/auth/reset-password/`
- **Auth:** Public
- **Request Body:**
```json
{
  "email": "alex@example.com",
  "otp": "654321",
  "new_password": "NewStrongPassword456!",
  "confirm_password": "NewStrongPassword456!"
}
```
- **Response (`200`):** Password updated; redirect user to Login.

### 4.10 Accept Updated Policies
- **Endpoint:** `POST /api/v1/auth/policies/accept/`
- **Auth:** Bearer Token
- **Request Body:** `{ "policy_document_ids": [3, 4] }`
- **Response (`200`):** `{ "accepted_policy_ids": [3, 4] }`

---

## 5. Profile APIs (`/api/v1/profile/`)

All endpoints below require `Authorization: Bearer <access_token>`.

### 5.1 Get Sports & Onboarding Questionnaire
- **Endpoint:** `GET /api/v1/profile/sports/`
- **Response (`200`):** Returns all 4 active sports (`padel`, `tennis`, `badminton`, `squash`), each with its 12 ordered questions and options (`id`, `text_key`, `display_order`).

### 5.2 Complete Profile Setup
- **Endpoint:** `POST /api/v1/profile/setup/`
- **Content-Type:** `application/json`
- **Request Body:**
```json
{
  "sport_codes": ["padel"],
  "answers": [
    { "question_id": 1, "option_id": 4 },
    { "question_id": 2, "option_id": 8 },
    { "question_id": 3, "option_id": 12 },
    { "question_id": 4, "option_id": 15 },
    { "question_id": 5, "option_id": 18 },
    { "question_id": 6, "option_id": 22 },
    { "question_id": 7, "option_id": 26 },
    { "question_id": 8, "option_id": 30 },
    { "question_id": 9, "option_id": 33 },
    { "question_id": 10, "option_id": 37 },
    { "question_id": 11, "option_id": 40 },
    { "question_id": 12, "option_id": 45 }
  ]
}
```
- **Response (`200`):** Returns full profile bundle (`user`, `profile`, `sports` with computed `display_level` & `is_provisional: true`, and `settings`).

### 5.3 Get My Profile
- **Endpoint:** `GET /api/v1/profile/me/`
- **Response (`200`):** Returns `{ "user", "profile", "sports", "settings" }`.
  - `user.profile_image_url`: full absolute URL (e.g. `https://.../media/profile_images/avatar.jpg`) or `null`.
  - `profile.is_new_player`: if `true`, display `"New Player"` instead of `reliability_percent`.
  - `profile.reliability_color`: `"green"` | `"orange"` | `"red"` | `"neutral"`.
  - `sports[i].is_provisional`: if `true`, show provisional dotted badge.

### 5.4 Update My Profile (Multipart Form Data ONLY)
- **Endpoint:** `PATCH /api/v1/profile/me/`
- **Content-Type:** `multipart/form-data` *(Sending `application/json` returns `415`)*
- **All fields are optional** (send only what changed; `email` cannot be edited):
  - `full_name` (Text)
  - `username` (Text, unique)
  - `date_of_birth` (Text, `YYYY-MM-DD`)
  - `gender` (Text: `male` | `female` | `other`)
  - `language` (Text: `fr` | `en` | `es` | `de` | `it` | `ar`)
  - `profile_image` (**File**: `.jpg`, `.jpeg`, `.png`, `.webp`, max **5 MB**)
  - `location_label` (Text)
  - `map_place_id` (Text)
  - `latitude` (Text, decimal)
  - `longitude` (Text, decimal)
  - `main_goal` (Text: `learn` | `play_for_fun` | `improve` | `compete` | `stay_fit`)
  - `sport_codes` (JSON-encoded string, e.g. `["padel","tennis"]`)
  - `answers` (JSON-encoded string, e.g. `[{"question_id":1,"option_id":5}]`)
- **Response (`200`):** Updated `{ "user", "profile", "sports", "settings" }` with full `user.profile_image_url`.

### 5.5 Get / Update Settings
- **Endpoints:** `GET /api/v1/profile/settings/` | `PATCH /api/v1/profile/settings/`
- **Request Body (`PATCH`, `application/json`, all fields optional):**
```json
{
  "language": "fr",
  "auto_level_post_enabled": true,
  "biometric_enabled": true,
  "share_location": true,
  "notify_push": true,
  "notify_email": true,
  "notify_nearby_games": true,
  "notify_chat": true,
  "search_radius_km": 25
}
```

### 5.6 Search Players
- **Endpoint:** `GET /api/v1/profile/search/?q=Alex&sport=padel`
- **Notes:** Automatically excludes blocked/blocking users.

### 5.7 View Public Player Profile
- **Endpoint:** `GET /api/v1/profile/users/<public_id>/`
- **Notes:** Returns `404` if either user blocked the other.

### 5.8 Block / Unblock / List Blocked Users
- **List:** `GET /api/v1/profile/blocks/`
- **Block:** `POST /api/v1/profile/blocks/` → `{ "target_public_id": "<uuid>" }` (`201`)
- **Unblock:** `DELETE /api/v1/profile/blocks/<public_id>/` (`200`)

---

## 6. Quick Flutter (`Dio`) Snippets

### Updating Profile + Uploading Image (`multipart/form-data`)
```dart
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';

Future<Response> updateProfile({
  required Dio dio,
  String? fullName,
  File? profileImage,
  List<String>? sportCodes,
  List<Map<String, int>>? answers,
}) async {
  final formData = FormData.fromMap({
    if (fullName != null) 'full_name': fullName,
    if (sportCodes != null) 'sport_codes': jsonEncode(sportCodes),
    if (answers != null) 'answers': jsonEncode(answers),
    if (profileImage != null)
      'profile_image': await MultipartFile.fromFile(
        profileImage.path,
        filename: profileImage.path.split('/').last,
      ),
  });

  return dio.patch(
    '/api/v1/profile/me/',
    data: formData,
    options: Options(contentType: 'multipart/form-data'),
  );
}
```
