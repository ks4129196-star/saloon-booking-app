# Salone - Salon Finder

A Flutter app for finding nearby salons and booking a slot, with its own
Node.js server in [`backend/`](backend/).

| Part | Technology |
| --- | --- |
| App | Flutter (Android, iOS, web, Windows, macOS) |
| Server | Node.js + Express + TypeScript |
| Database | PostgreSQL with Prisma |
| Sign-in | Email + password (bcrypt) or a 6-digit emailed code; JWT access tokens with rotating refresh tokens |
| Permissions | Roles: customer, salon owner, admin (checked by the server on every request) |
| Live updates | Socket.IO: queue sizes, booked slots and bookings update without refreshing |
| Payments | Razorpay (UPI / cards), optional; customers can always pay at the salon |
| Assistant | Claude, called from the server so the API key never ships in the app |

## Run it on your computer

1. Start the server: follow [backend/README.md](backend/README.md). It runs on
   `http://localhost:4000`.
2. Run the app:

   ```powershell
   flutter pub get
   flutter run -d windows
   ```

   The app talks to `http://localhost:4000` by default. To use another server:

   ```powershell
   flutter run --dart-define=API_URL=https://api.yourdomain.com
   ```

   The Android emulator uses `10.0.2.2` automatically. On a physical phone,
   set `API_URL` to your computer's LAN address (for example,
   `http://192.168.1.20:4000`) and keep both devices on the same network.

Run the app's tests with `flutter test`, and the server's with `npm test` in
`backend/`.

## Standalone Python OTP email utility

The app's registration OTP is sent by the backend. For a separate, manual
email test, the optional [Python OTP utility](scripts/otp_verification.py)
uses Gmail SMTP without storing credentials in the script. In PowerShell:

```powershell
$env:SMTP_HOST = "smtp.gmail.com"
$env:SMTP_PORT = "465"
$env:SMTP_USER = "you@gmail.com"
$env:MAIL_FROM = $env:SMTP_USER
python scripts\otp_verification.py
```

Enter a Gmail App Password at the hidden prompt. Do not put it in source code
or commit it to the repository.

## How it fits together

- **Sign-up:** the server emails a 6-digit code; the account works once the
  code is entered. **Log in** with an emailed code (default) or a password.
  The app stays signed in between launches (the refresh token is kept in the
  device's secure storage).
- **Roles:** on sign-up, people choose **Customer** or **Shopkeeper**.
  Shopkeepers (the `owner` role in the API) add and run their own salons
  (details, services, chairs, live queue, bookings). Owners add their
  stylists as **Staff** (Manage salon → Staff, by the email they signed up
  with): staff run the queue and chair status from the Staff dashboard but
  cannot change the salon, prices, hours or chairs. See
  [HANDOVER.md](HANDOVER.md) for the full permissions table. **Admins** have full
  access: the Admin dashboard (stats), every salon and booking, and
  **Users & roles** (change roles, delete accounts). Nobody can sign up as an
  admin; make the first one with `npm run make-admin -- you@example.com`.
- **Booking:** the server works out the price, checks opening hours and
  makes sure a slot is booked only once.
- **Paying online** (Android and iOS): the slot is held for 15 minutes while
  the customer pays in Razorpay Checkout; the server checks Razorpay's
  signature before confirming.
- The old `supabase/` setup is no longer used.
