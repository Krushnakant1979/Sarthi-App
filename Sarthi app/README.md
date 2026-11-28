# Sarthi Mobile App (`Sarthi app`)

This is the Flutter mobile codebase for **Sarthi**, supporting User, Captain, and Admin flavors from one shared project.

---

## Local Setup

1. Add your own `google-services.json` inside `android/app/`.
2. Configure your local `.env` and `android/local.properties` files with your Maps API key (never commit secret files).
3. Install dependencies:
   ```bash
   flutter pub get
   ```

---

## Running Locally

Match `--flavor` with the corresponding `-t` entrypoint:

```bash
# User app
flutter run --flavor user -t lib/main_user.dart

# Captain app
flutter run --flavor captain -t lib/main_captain.dart
```

---

## Checks & Firebase Rules

Run static analysis and tests:
```bash
flutter analyze
flutter test
```

Deploy Firebase rules to your own Firebase project:
```bash
firebase deploy --only firestore:rules,database --project <your-firebase-project-id>
```
