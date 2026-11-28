# Sarthi — Ride-Hailing & Parcel Delivery App

**Sarthi** is a ride-booking and parcel delivery platform (Bike, Auto, Cab, and Parcel) built with **Flutter**, **React**, **Next.js**, and **Firebase**.

---

## Project Structure

| Folder | Description | Stack |
| :--- | :--- | :--- |
| **`Sarthi app/`** | Mobile application codebase for **Users**, **Captains (Drivers)**, and **Admins** | Flutter, Dart, Riverpod, GoRouter, Firebase |
| **`Admin Dashboard/`** | Web admin panel for managing rides, drivers, users, pricing, payouts, and support | React, Vite, Recharts, Firebase |
| **`Policy/`** | Web portal with service overview, web booking, and captain onboarding | Next.js, React, Firebase |

---

## Main Features

### User App
- Sign up and sign in using Email/Password or Google Sign-In
- Search pickup and drop locations on the map with live route and fare estimates
- Book **Bike, Auto, Cab, or Parcel** rides and track captains live on the map
- Ride OTP verification, trip history, emergency SOS alert, support tickets, and ride ratings

### Captain App
- Submit KYC and vehicle details for verification
- Go online/offline and broadcast live location while active
- Receive incoming ride requests, verify rider OTP, complete trips, and view earnings

### Admin Dashboard & Portal
- Review and verify captain KYC applications
- Manage vehicle fare rules, rides, user accounts, payouts, reviews, and support tickets

---

## Tech Stack

- **Mobile:** Flutter, Riverpod, GoRouter, Geolocator, Dio
- **Backend Services:** Firebase Authentication, Cloud Firestore, Firebase Realtime Database, Firebase App Check
- **Web:** React + Vite (`Admin Dashboard`), Next.js (`Policy`)

---

## Running Locally

### 1. Add Local Config Files
Environment files are ignored by Git. Configure your own Firebase project (`google-services.json`) and API keys locally before running:

- Add your local environment files (`Sarthi app/.env`, `Sarthi app/android/local.properties`, `Admin Dashboard/.env`, and `Policy/.env.local`) with your own Firebase and Maps API keys.

### 2. Run the Flutter Mobile App (`Sarthi app/`)
```bash
cd "Sarthi app"
flutter pub get

# User app
flutter run --flavor user -t lib/main_user.dart

# Captain app
flutter run --flavor captain -t lib/main_captain.dart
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
firebase deploy --only firestore:rules,database --project <your-firebase-project-id>
```
