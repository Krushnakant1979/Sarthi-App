# Sarthi — Ride-Hailing & Parcel Delivery App

**Sarthi** is a complete ride-booking and parcel delivery platform (Bike, Auto, Cab, and Parcel) built with **Flutter**, **React**, **Next.js**, and **Firebase**.

---

## What Is Inside This Repository

| Folder | What It Is | Built With |
| :--- | :--- | :--- |
| **`Sarthi app/`** | Mobile apps for **Users**, **Captains (Drivers)**, and **Admins** (3 app flavors in one codebase) | Flutter, Dart, Riverpod, GoRouter, Firebase |
| **`Admin Dashboard/`** | Web admin dashboard to manage rides, drivers, users, pricing, payouts, reviews, and SOS alerts | React, Vite, Recharts, Firebase |
| **`Policy/`** | Web portal with service info, web ride booking, and online captain registration | Next.js, React, MapLibre GL, Firebase |

---

## Main Features

### 1. User App (`com.example.rapido_app.user`)
- Sign up and log in with **Email/Password** or **Google Sign-In**
- Search pickup and drop locations using **Ola Maps** (with OSRM routing fallback)
- View nearby online captains moving in real time on the map
- Request **Bike, Auto, Cab, or Parcel** rides with live fare calculation and ride OTP
- Live trip tracking, emergency **SOS Shield**, ride history, support tickets, and captain ratings

### 2. Captain App (`com.example.rapido_app.captain`)
- Upload KYC & vehicle documents for admin verification
- Go online/offline and share live GPS location via Firebase Realtime Database
- Receive ride requests one-by-one (sequential dispatch), accept or decline rides, verify rider OTP, and complete trips
- View trip history and earnings breakdown

### 3. Admin App & Web Dashboard (`com.example.rapido_app.admin` / `Admin Dashboard/`)
- Verify or reject captain KYC applications
- Update dynamic fare rules (base fare, per-km rate, surge, minimum fare)
- Track live rides, force-cancel stuck rides, settle captain payouts, and moderate reviews
- Monitor support tickets and active emergency SOS alerts

---

## Safety, Reliability & Backend Protections

- **No Duplicate Bookings or Double Payouts:** Critical actions (ride booking, captain acceptance, ride status changes, payouts, and ratings) use atomic **Firestore Transactions** (`runTransaction`).
- **Role-Based Access Control:** Admin self-signup is blocked in the app, and [Firestore rules](Sarthi%20app/firestore.rules) enforce who can read or update users, rides, payouts, and fare settings.
- **Per-User Rate Limiting:** [Firestore rules](Sarthi%20app/firestore.rules) and [Realtime Database rules](Sarthi%20app/database.rules.json) limit rapid repeat requests (ride requests, tickets, SOS alerts, reviews, issues, and 1-second live GPS updates).
- **App Check Ready:** Debug builds use App Check debug provider, while release builds switch to **Play Integrity**.

---

## Tech Stack

- **Mobile:** Flutter, Riverpod, GoRouter, Dio, Geolocator, Google Sign-In
- **Backend & Database:** Firebase Authentication, Cloud Firestore, Firebase Realtime Database, Firebase App Check, Crashlytics, Analytics
- **Maps & Media:** Ola Maps API, OSRM (route fallback), Cloudinary (image uploads)
- **Web:** React + Vite (`Admin Dashboard`), Next.js (`Policy`)

---

## How to Run Locally

### 1. Setup Environment Files
Sensitive `.env` files are ignored by Git for security. Create these locally before running:

- **`Sarthi app/.env`**
  ```env
  OLA_MAPS_API_KEY=your_ola_maps_key
  ```
- **`Sarthi app/android/local.properties`** (add your Android SDK paths and Ola Maps key)
  ```properties
  OLA_MAPS_API_KEY=your_ola_maps_key
  ```
- **`Admin Dashboard/.env`**
  ```env
  VITE_FIREBASE_API_KEY=...
  VITE_FIREBASE_AUTH_DOMAIN=...
  VITE_FIREBASE_PROJECT_ID=...
  VITE_FIREBASE_STORAGE_BUCKET=...
  VITE_FIREBASE_MESSAGING_SENDER_ID=...
  VITE_FIREBASE_APP_ID=...
  ```
- **`Policy/.env.local`**
  ```env
  NEXT_PUBLIC_OLA_MAPS_API_KEY=your_ola_maps_key
  ```

### 2. Run the Mobile App (`Sarthi app/`)
Make sure the `--flavor` and `-t` entrypoint match:

```bash
cd "Sarthi app"
flutter pub get

# User App
flutter run --flavor user -t lib/main_user.dart

# Captain App
flutter run --flavor captain -t lib/main_captain.dart

# Admin App
flutter run --flavor admin -t lib/main_admin.dart
```

Run tests:
```bash
flutter test
```

### 3. Run the Admin Dashboard (`Admin Dashboard/`)
```bash
cd "Admin Dashboard"
npm install
npm run dev
```

### 4. Run the Web Portal (`Policy/`)
```bash
cd Policy
npm install
npm run dev
```

### 5. Deploy Firebase Rules
```bash
cd "Sarthi app"
firebase login
firebase deploy --only firestore:rules,database --project rapido-app-8745a
```
