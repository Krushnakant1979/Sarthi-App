# Sarthi Mobile App (`Sarthi app`)

This is the Flutter mobile codebase for **Sarthi**, containing three apps built from one shared project using Android product flavors:

- **User (`com.example.rapido_app.user`)** — Book Bike, Auto, Cab, and Parcel rides, track captains live, send SOS alerts, submit support tickets, and rate rides.
- **Captain (`com.example.rapido_app.captain`)** — Upload KYC documents, share live GPS, accept rides, verify rider OTP, and track earnings.
- **Admin (`com.example.rapido_app.admin`)** — Approve captains, manage fare pricing, settle captain payouts, and respond to support tickets and SOS alerts.

---

## Setup

1. Place your `google-services.json` inside `android/app/`.
2. Create `Sarthi app/.env`:
   ```env
   OLA_MAPS_API_KEY=your_ola_maps_key
   ```
3. Add `OLA_MAPS_API_KEY=your_ola_maps_key` to `android/local.properties`.
4. Install dependencies:
   ```bash
   flutter pub get
   ```

---

## Running Each App (Debug)

Always match `--flavor` with its `-t` entrypoint file:

```bash
# User app
flutter run --flavor user -t lib/main_user.dart

# Captain app
flutter run --flavor captain -t lib/main_captain.dart

# Admin app
flutter run --flavor admin -t lib/main_admin.dart
```

---

## Production Release Builds

Release entrypoints enable **Play Integrity** App Check (`env: 'prod'`):

```bash
flutter build apk --release --flavor user -t lib/main_prod.dart
flutter build apk --release --flavor captain -t lib/main_captain_prod.dart
flutter build apk --release --flavor admin -t lib/main_admin_prod.dart
```

---

## Verification & Firebase Rules

Run static checks and unit/widget tests:
```bash
flutter analyze
flutter test
```

Deploy Firestore & Realtime Database security rules:
```bash
firebase deploy --only firestore:rules,database --project rapido-app-8745a
```
