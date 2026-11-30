import getpass
import os
import secrets
import smtplib
import ssl
import sys
import time
from email.message import EmailMessage


def main() -> int:
    host = os.getenv("SMTP_HOST", "smtp.gmail.com").strip()
    try:
        port = int(os.getenv("SMTP_PORT", "465"))
    except ValueError:
        print("SMTP_PORT must be a valid port number.", file=sys.stderr)
        return 1

    username = os.getenv("SMTP_USER", "").strip()
    sender = os.getenv("MAIL_FROM", username).strip()
    password = os.getenv("SMTP_PASSWORD") or getpass.getpass("SMTP password: ")

    if not username or not sender or not password:
        print("Set SMTP_USER and MAIL_FROM; enter the SMTP password when prompted.", file=sys.stderr)
        return 1

    recipient = input("Enter your email: ").strip()
    if not recipient:
        print("Recipient email is required.", file=sys.stderr)
        return 1

    code = f"{secrets.randbelow(1_000_000):06d}"
    message = EmailMessage()
    message["Subject"] = "OTP Verification"
    message["From"] = sender
    message["To"] = recipient
    message.set_content(f"Your verification code is {code}. It expires in 10 minutes.")

    try:
        if port == 465:
            with smtplib.SMTP_SSL(
                host, port, context=ssl.create_default_context(), timeout=20
            ) as server:
                server.login(username, password)
                server.send_message(message)
        else:
            with smtplib.SMTP(host, port, timeout=20) as server:
                server.ehlo()
                server.starttls(context=ssl.create_default_context())
                server.ehlo()
                server.login(username, password)
                server.send_message(message)
    except (OSError, smtplib.SMTPException) as error:
        print(f"Could not send the verification email: {error}", file=sys.stderr)
        return 1

    print("Verification email sent.")
    expires_at = time.monotonic() + 600
    entered_code = input("Enter the OTP: ").strip()
    if time.monotonic() > expires_at:
        print("OTP expired.")
        return 1
    if secrets.compare_digest(entered_code, code):
        print("OTP verified.")
        return 0

    print("Invalid OTP.")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
