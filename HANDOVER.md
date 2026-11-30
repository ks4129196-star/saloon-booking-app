# Handover

What was delivered for each milestone, how to check it, and what to hand
over. Fill in the dates and sign the checklist at the end.

## Milestones

| # | Milestone | Deliverable | Where it is | Acceptance evidence | Target date | Done |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Prototype | Login, shop list, shop detail screen | `lib/auth/`, `lib/salons/home_screen.dart`, `lib/salons/salon_detail_page.dart` | Founder tests on phone/browser (see [Demo script](#demo-script), steps 1-3) | [DATE] | ☐ |
| 2 | Data model | Shop, user, role, chair, queue records | `backend/prisma/schema.prisma` (`Salon`, `User`, `Role`, `SalonStaff`, `Chair`, `QueueToken`), permissions in `backend/src/auth/rbac.ts` | Schema and access-control demo: `backend/tests/roles.test.ts`, `backend/tests/staff.test.ts` | [DATE] | ☐ |
| 3 | Owner dashboard | Edit profile, prices, hours, chair/queue status | `lib/owner/salon_editor_screen.dart` (Details, Chairs, Services, Bookings, Staff tabs), `lib/owner/staff_dashboard_screen.dart` | Test with a dummy shop (steps 4-6) | [DATE] | ☐ |
| 4 | Staff flow | Start/complete service; restricted permissions | `staff` role; owners add staff in the salon's **Staff** tab; staff use the **Staff dashboard** | Role-based test cases: `backend/tests/staff.test.ts` (steps 7-9) | [DATE] | ☐ |
| 5 | Customer flow | Browse shops and see updated status/time | Home list with live wait times, filters (Least wait, Open now, Wait under 15 min), salon page, walk-in token, booking | End-to-end demo (steps 10-12) | [DATE] | ☐ |
| 6 | Handover | Code, docs, deployment and test notes | This file, `README.md`, `backend/README.md`, `backend/DEPLOY.md` | Handover checklist signed | [DATE] | ☐ |

## Roles and what each can do

The server checks every request; the app only hides what a role cannot use.

| Action | Customer | Staff | Owner | Admin |
| --- | :-: | :-: | :-: | :-: |
| Browse salons, live wait and chair status | ✓ | ✓ | ✓ | ✓ |
| Book, take a walk-in token, cancel own | ✓ | ✓ | ✓ | ✓ |
| Run the queue: call, start, complete, no-show, add walk-ins | | own salons | own salons | all |
| Set chair status (free / busy / on break) | | own salons | own salons | all |
| See the salon's bookings | | own salons | own salons | all |
| Cancel a customer's appointment | | | own salons | all |
| Edit salon details, hours, prices, add/rename/remove chairs | | | own salons | all |
| Add or remove staff | | | own salons | all |
| Create or delete salons | | | own | all |
| Users, roles, stats, all bookings | | | | ✓ |

Staff accounts: the stylist signs up as a customer, then the owner adds them
by email in **Manage salon → Staff**. That makes them staff. Removing them from
their last salon (or deleting the salon) makes them a customer again.

## Demo script

Run the server (`backend/README.md`) and the app (`README.md`), then:

1. Open the app: the salon list loads without signing in.
2. Sign up as a customer (code arrives by email), then log out and log in.
3. Open a salon: services, prices, chairs, queue and slots show.
4. Sign up a second account as a **Shopkeeper**. Add a salon (name, hours,
   location), then add services with prices and a few chairs.
5. Change the opening hours and a price; the customer's list updates.
6. Set a chair on break; the customer sees it within a second.
7. As the owner, open **Staff** and add the customer from step 2 by email.
8. Sign in as that staff member: the menu shows **Staff dashboard** only (no
   Manage salons). Add a walk-in, **Start** it on a chair, then **Complete** it.
9. As staff, try to change a price or open another salon: the server refuses.
10. As a customer, filter by **Wait under 15 min** and **Least wait**.
11. Take a walk-in token; watch its place and wait update as staff call and
    serve people ahead.
12. Book a slot; it disappears for other customers and appears on the Staff
    dashboard.

## Tests

| What | Command | Expected |
| --- | --- | --- |
| Server (API, roles, staff, queue, bookings, payments) | `cd backend` then `npm test` | 98 passed |
| App (models, widgets, layouts) | `flutter test` | all passed |
| Static checks | `flutter analyze`, `cd backend` then `npx tsc --noEmit` | no issues |

The server tests use an in-memory PostgreSQL, so they need no database.

## Deployment

- Server: `backend/DEPLOY.md` (Render + Neon, free tier). After pulling new
  code, apply migrations with `npm run db:deploy`.
- App: build with `--dart-define=API_URL=https://your-api` (see `README.md`).
- Secrets live only in `backend/.env` locally and in the host's environment
  settings. Never commit them.
- First admin: `npm run make-admin -- you@example.com`.

## Handover checklist

| Item | Checked by | Date |
| --- | --- | --- |
| Source code in the client's Git repository, default branch up to date | | |
| `README.md`, `backend/README.md`, `backend/DEPLOY.md` and this file reviewed | | |
| Server deployed; `/health` returns OK | | |
| Database migrations applied (`npm run db:deploy`) | | |
| Admin account created for the client | | |
| Secrets (database, JWT, SMTP, Razorpay, Anthropic) handed over securely and rotated | | |
| `npm test` and `flutter test` pass on the client's machine | | |
| Demo script steps 1-12 walked through with the founder | | |

Signed (client): ______________________ Date: __________

Signed (developer): ___________________ Date: __________
