import html
import json
import logging
import re
import smtplib
import time
from email.message import EmailMessage
from email.utils import formataddr
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, Request, build_opener

from app.settings import Settings


logger = logging.getLogger(__name__)

COPY = {
    "es": {
        "activar": ("Activa tu cuenta", "Crea la contraseña de tu cuenta administrativa.", "Activar cuenta"),
        "recuperar": ("Restablece tu contraseña", "Usa este enlace para configurar una contraseña nueva.", "Restablecer contraseña"),
        "reactivar": ("Recupera tu acceso pastoral", "Usa este enlace para volver a activar tu cuenta y configurar una contraseña nueva.", "Recuperar acceso"),
        "ignore": "Si no esperabas este correo, puedes ignorarlo.",
        "validity": "El enlace vence en {duration}.",
        "hours": "{count} horas",
        "minutes": "{count} minutos",
        "sender": "Portal de la iglesia",
    },
    "en": {
        "activar": ("Activate your account", "Create a password for your staff account.", "Activate account"),
        "recuperar": ("Reset your password", "Use this link to set a new password.", "Reset password"),
        "reactivar": ("Restore your pastoral access", "Use this link to reactivate your account and set a new password.", "Restore access"),
        "ignore": "If you weren't expecting this email, you can ignore it.",
        "validity": "The link expires in {duration}.",
        "hours": "{count} hours",
        "minutes": "{count} minutes",
        "sender": "Church portal",
    },
}
PATHS = {"activar": "activar-cuenta", "recuperar": "restablecer-contrasena", "reactivar": "activar-cuenta"}
BRAND_PRIMARY = "#143b47"
BRAND_SECONDARY = "#08776d"


def brand_color(value: str | None, fallback: str) -> str:
    return value if value and re.fullmatch(r"#[0-9a-fA-F]{6}", value) else fallback


def contrast_text(color: str) -> str:
    channels = [int(color[index:index + 2], 16) / 255 for index in (1, 3, 5)]
    linear = [channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4 for channel in channels]
    luminance = sum(channel * weight for channel, weight in zip(linear, (0.2126, 0.7152, 0.0722)))
    return "#172e28" if luminance > 0.179 else "#ffffff"


def render_account_html(
    *, institution: str, subject: str, introduction: str, button: str, url: str,
    validity: str, ignore: str, language: str,
    colors: tuple[str | None, str | None] | None = None,
) -> str:
    primary = brand_color(colors[0] if colors else None, BRAND_PRIMARY)
    secondary = brand_color(colors[1] if colors else None, BRAND_SECONDARY)
    on_primary, on_secondary = contrast_text(primary), contrast_text(secondary)
    institution, subject, introduction, button, url, validity, ignore = map(
        html.escape, (institution, subject, introduction, button, url, validity, ignore),
    )
    return f"""<!doctype html>
<html lang="{language}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<style>@media screen and (max-width: 620px) {{ .mail-card {{ width: 100% !important; }} .mail-pad {{ padding: 24px !important; }} }}</style>
</head><body style="margin:0;padding:0;background:#f3f6f7;color:#203b46;font-family:Arial,Helvetica,sans-serif;">
<table role="presentation" cellpadding="0" cellspacing="0" width="100%" style="background:#f3f6f7;"><tr><td align="center" style="padding:32px 12px;">
<table role="presentation" class="mail-card" cellpadding="0" cellspacing="0" width="100%" style="width:100%;max-width:580px;background:#ffffff;border:1px solid #dce6e8;border-radius:12px;">
<tr><td class="mail-pad" style="padding:28px 36px;background:{primary};color:{on_primary};border-radius:12px 12px 0 0;">
<p style="margin:0;font-size:16px;line-height:1.5;font-weight:700;color:{on_primary};">{institution}</p></td></tr>
<tr><td class="mail-pad" style="padding:32px 36px 36px;">
<h1 style="margin:0 0 16px;font-size:26px;line-height:1.2;color:#203b46;">{subject}</h1>
<p style="margin:0 0 26px;font-size:16px;line-height:1.6;color:#203b46;">{introduction}</p>
<table role="presentation" cellpadding="0" cellspacing="0"><tr><td bgcolor="{secondary}" style="border-radius:8px;background:{secondary};">
<a href="{url}" style="display:inline-block;padding:13px 22px;color:{on_secondary};font-size:16px;font-weight:700;text-decoration:none;">{button}</a>
</td></tr></table>
<p style="margin:24px 0 12px;padding:14px 16px;border-left:4px solid {secondary};background:#f3f6f7;font-size:14px;line-height:1.5;">{validity}</p>
<p style="margin:0;font-size:14px;line-height:1.5;color:#58727c;">{ignore}</p>
</td></tr></table>
</td></tr></table></body></html>"""


class KeepProviderOrigin(HTTPRedirectHandler):
    def redirect_request(self, request, response, code, message, headers, new_url):
        # Do not forward a credential header to redirects.
        return None


def send_account_message(
    settings: Settings, recipient: str, purpose: str, language: str, token: str, institution: str | None,
    colors: tuple[str | None, str | None] | None = None,
) -> bool:
    if settings.email_provider == "disabled":
        return False
    if settings.email_provider == "brevo" and settings.environment != "production" and recipient.lower() != settings.email_test_recipient:
        logger.warning("Correo transaccional omitido por la lista de destinatarios del ambiente.")
        return False

    copy = COPY[language]
    subject, introduction, button = copy[purpose]
    duration = (
        copy["hours"].format(count=settings.invitation_hours)
        if purpose in ("activar", "reactivar") else copy["minutes"].format(count=settings.recovery_minutes)
    )
    url = f"{settings.base_url}/{PATHS[purpose]}?{urlencode({'token': token, 'lang': language})}"
    validity = copy["validity"].format(duration=duration)
    text = f"{introduction}\n\n{button}: {url}\n\n{validity}\n{copy['ignore']}\n"
    sender_name = settings.email_from_name or institution or copy["sender"]
    body = render_account_html(
        institution=institution or sender_name, subject=subject, introduction=introduction, button=button,
        url=url, validity=validity, ignore=copy["ignore"], language=language, colors=colors,
    )

    for attempt in range(3):
        try:
            if settings.email_provider == "mailpit":
                message = EmailMessage()
                message["Subject"] = subject
                message["From"] = formataddr((sender_name, settings.email_from))
                message["To"] = recipient
                if settings.email_reply_to:
                    message["Reply-To"] = settings.email_reply_to
                message.set_content(text)
                message.add_alternative(body, subtype="html")
                with smtplib.SMTP("mailpit", 1025, timeout=4) as smtp:
                    smtp.send_message(message)
            else:
                payload = {
                    "sender": {"email": settings.email_from, "name": sender_name},
                    "to": [{"email": recipient}], "subject": subject, "textContent": text, "htmlContent": body,
                }
                if settings.email_reply_to:
                    payload["replyTo"] = {"email": settings.email_reply_to}
                request = Request(
                    settings.brevo_api_url + "/smtp/email",
                    method="POST",
                    headers={"api-key": settings.brevo_api_key, "Content-Type": "application/json"},
                    data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
                )
                with build_opener(KeepProviderOrigin()).open(request, timeout=4) as response:
                    if response.status != 201:
                        logger.warning("Brevo respondió con un estado de envío inesperado.")
                        return False
            return True
        except HTTPError as error:
            with error:
                transient = error.code == 429 or error.code >= 500
                wait = error.headers.get("Retry-After", "")
                try:
                    delay = int(wait)
                except ValueError:
                    delay = 2**attempt
                if not transient or delay > 15:
                    break
        except smtplib.SMTPResponseException as error:
            if not 400 <= error.smtp_code < 500:
                break
            delay = 2**attempt
        except (URLError, OSError, smtplib.SMTPException):
            delay = 2**attempt
        if attempt < 2:
            time.sleep(max(0, delay))
    logger.warning("Falló el envío de correo transaccional (%s).", settings.email_provider)
    return False
