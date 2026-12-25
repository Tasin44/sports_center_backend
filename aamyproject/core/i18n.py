"""
Lightweight i18n message catalog (OCP-friendly: add languages without modifying services).
Languages: fr (default), en (fallback), es, de, it, ar.
"""

from typing import Any, Mapping
from django.conf import settings

MESSAGES: dict[str, dict[str, str]] = {
    "en": {
        # Auth
        "auth.signup.success": "Account created. Please verify your email with the 6-digit OTP sent to your inbox.",
        "auth.otp.verified": "Email verified successfully. You can now log in.",
        "auth.otp.resent": "A new verification code has been sent to your email.",
        "auth.otp.invalid": "Invalid verification code.",
        "auth.otp.expired": "Verification code has expired. Please request a new one.",
        "auth.otp.too_many_attempts": "Too many failed attempts. Please request a new verification code.",
        "auth.otp.rate_limited": "Please wait before requesting another verification code.",
        "auth.login.success": "Logged in successfully.",
        "auth.login.invalid_credentials": "Invalid email or password.",
        "auth.login.email_not_verified": "Please verify your email address before logging in.",
        "auth.login.account_suspended": "Your account is currently suspended.",
        "auth.login.account_deleted": "This account is no longer active.",
        "auth.login.policy_reaccept_required": "Please accept the latest Privacy Policy and Terms of Service to continue.",
        "auth.logout.success": "Logged out successfully.",
        "auth.token.refreshed": "Token refreshed successfully.",
        "auth.token.invalid": "Invalid or expired refresh token.",
        "auth.email.already_exists": "An account with this email already exists.",
        "auth.email.already_verified": "Your email address is already verified.",
        "auth.username.already_exists": "This username is already taken.",
        "auth.policy.required": "You must accept the Privacy Policy and Terms of Service.",
        "auth.policy.accepted": "Policy accepted successfully.",
        "auth.policy.not_found": "Requested policy document was not found.",
        "auth.policies.fetched": "Policies retrieved successfully.",
        "auth.password.forgot_sent": "If an account exists with this email, a reset code has been sent.",
        "auth.password.reset_success": "Password reset successfully. Please log in with your new password.",
        "auth.password.mismatch": "Password and confirm password do not match.",
        # Email subjects & bodies
        "email.verify.subject": "Padelink — Verify your email",
        "email.verify.body": "Your 6-digit verification code is: {code}. It is valid for 24 hours.",
        "email.reset.subject": "Padelink — Password reset code",
        "email.reset.body": "Your 6-digit password reset code is: {code}. It is valid for 24 hours.",
        # Profile
        "profile.setup.success": "Profile setup completed successfully.",
        "profile.updated": "Profile updated successfully.",
        "profile.fetched": "Profile retrieved successfully.",
        "profile.not_found": "User profile not found.",
        "profile.sports.required": "Please select at least one sport.",
        "profile.sports.invalid": "One or more selected sports are invalid.",
        "profile.questions.invalid": "One or more questionnaire answers are invalid.",
        "profile.settings.updated": "Settings updated successfully.",
        "profile.block.created": "User blocked successfully.",
        "profile.block.removed": "User unblocked successfully.",
        "profile.block.self": "You cannot block yourself.",
        # Common
        "common.validation_error": "Invalid input data.",
        "common.forbidden": "You do not have permission to perform this action.",
        "common.not_found": "Resource not found.",
        "common.internal_error": "An unexpected error occurred.",
    },
    "fr": {
        # Auth
        "auth.signup.success": "Compte créé. Veuillez vérifier votre e-mail avec le code OTP à 6 chiffres envoyé.",
        "auth.otp.verified": "E-mail vérifié avec succès. Vous pouvez maintenant vous connecter.",
        "auth.otp.resent": "Un nouveau code de vérification a été envoyé à votre adresse e-mail.",
        "auth.otp.invalid": "Code de vérification invalide.",
        "auth.otp.expired": "Le code de vérification a expiré. Veuillez en demander un nouveau.",
        "auth.otp.too_many_attempts": "Trop de tentatives échouées. Veuillez demander un nouveau code.",
        "auth.otp.rate_limited": "Veuillez patienter avant de demander un nouveau code de vérification.",
        "auth.login.success": "Connexion réussie.",
        "auth.login.invalid_credentials": "Adresse e-mail ou mot de passe incorrect.",
        "auth.login.email_not_verified": "Veuillez vérifier votre adresse e-mail avant de vous connecter.",
        "auth.login.account_suspended": "Votre compte est actuellement suspendu.",
        "auth.login.account_deleted": "Ce compte n'est plus actif.",
        "auth.login.policy_reaccept_required": "Veuillez accepter la dernière Politique de confidentialité et les Conditions d'utilisation.",
        "auth.logout.success": "Déconnexion réussie.",
        "auth.token.refreshed": "Jeton actualisé avec succès.",
        "auth.token.invalid": "Jeton de rafraîchissement invalide ou expiré.",
        "auth.email.already_exists": "Un compte avec cette adresse e-mail existe déjà.",
        "auth.email.already_verified": "Votre adresse e-mail est déjà vérifiée.",
        "auth.username.already_exists": "Ce nom d'utilisateur est déjà pris.",
        "auth.policy.required": "Vous devez accepter la Politique de confidentialité et les Conditions d'utilisation.",
        "auth.policy.accepted": "Politique acceptée avec succès.",
        "auth.policy.not_found": "Le document de politique demandé est introuvable.",
        "auth.policies.fetched": "Politiques récupérées avec succès.",
        "auth.password.forgot_sent": "Si un compte existe avec cette adresse e-mail, un code de réinitialisation a été envoyé.",
        "auth.password.reset_success": "Mot de passe réinitialisé avec succès. Veuillez vous connecter.",
        "auth.password.mismatch": "Les mots de passe ne correspondent pas.",
        # Email subjects & bodies
        "email.verify.subject": "Padelink — Vérifiez votre adresse e-mail",
        "email.verify.body": "Votre code de vérification à 6 chiffres est : {code}. Il est valable 24 heures.",
        "email.reset.subject": "Padelink — Code de réinitialisation du mot de passe",
        "email.reset.body": "Votre code de réinitialisation à 6 chiffres est : {code}. Il est valable 24 heures.",
        # Profile
        "profile.setup.success": "Configuration du profil terminée avec succès.",
        "profile.updated": "Profil mis à jour avec succès.",
        "profile.fetched": "Profil récupéré avec succès.",
        "profile.not_found": "Profil utilisateur introuvable.",
        "profile.sports.required": "Veuillez sélectionner au moins un sport.",
        "profile.sports.invalid": "Un ou plusieurs sports sélectionnés sont invalides.",
        "profile.questions.invalid": "Une ou plusieurs réponses au questionnaire sont invalides.",
        "profile.settings.updated": "Paramètres mis à jour avec succès.",
        "profile.block.created": "Utilisateur bloqué avec succès.",
        "profile.block.removed": "Utilisateur débloqué avec succès.",
        "profile.block.self": "Vous ne pouvez pas vous bloquer vous-même.",
        # Common
        "common.validation_error": "Données d'entrée invalides.",
        "common.forbidden": "Vous n'avez pas la permission d'effectuer cette action.",
        "common.not_found": "Ressource introuvable.",
        "common.internal_error": "Une erreur inattendue s'est produite.",
    },
}


def resolve_language(request=None, user=None, explicit: str | None = None) -> str:
    supported = getattr(settings, "SUPPORTED_LANGUAGES", ("fr", "en", "es", "de", "it", "ar"))
    fallback = getattr(settings, "FALLBACK_LANGUAGE", "en")
    default_lang = getattr(settings, "DEFAULT_LANGUAGE", "fr")

    if explicit and explicit[:2].lower() in supported:
        return explicit[:2].lower()

    if user is not None and getattr(user, "is_authenticated", False):
        user_lang = getattr(user, "language", None)
        if user_lang and user_lang in supported:
            return user_lang

    if request is not None:
        header = request.headers.get("Accept-Language", "")
        if header:
            primary = header.split(",")[0].strip().split("-")[0].lower()
            if primary in supported:
                return primary
            return fallback

    return default_lang


def translate(key: str, language: str = "fr", params: Mapping[str, Any] | None = None) -> str:
    fallback = getattr(settings, "FALLBACK_LANGUAGE", "en")
    catalog = MESSAGES.get(language) or MESSAGES.get(fallback, {})
    template = catalog.get(key) or MESSAGES.get(fallback, {}).get(key) or key
    if params:
        return template.format(**params)
    return template
