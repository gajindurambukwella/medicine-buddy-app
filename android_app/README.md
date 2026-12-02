# Medicine Buddy Android app

Medicine Buddy is a Flutter Android app for elders and the family members who help manage their medication schedule. The logo is in [`assets/medicine_buddy_logo.svg`](assets/medicine_buddy_logo.svg).

## How it works

- On first launch, choose **Family member** or **Elder**. The role is saved on the device. Family users see sign-in until they have an active account session; elder devices start the anonymous pairing flow.
- Family users can create several elder profiles. Each profile receives an Elder ID. An elder phone requests access with that ID; a family member approves the request and the elder enters the one-time code.
- Family members enter medicine details and schedules from the current prescription or pharmacy label. Schedules support multiple daily times, weekdays, and optional start and end dates.
- The elder screen shows today's doses with **Taken** and **Not taken** actions. Schedule data is cached on the elder phone; queued responses sync when the phone reconnects.
- Dose history, optional stock counts, and low-stock estimates are available to family members.
- The optional pack scanner uses on-device Latin-script OCR. Review every suggested name and strength before saving. The image is not uploaded or saved automatically.
- English, Sinhala, and Tamil are available. Sinhala and Tamil safety wording is a first pass; have fluent speakers review it before real medication use.

## Reminders and alerts

- Elder reminders are local Android notifications. The app schedules reminders up to 14 days ahead and repeats the prompt once per minute during the first five minutes after a scheduled dose.
- If the elder records no response, the backend creates a missed-dose record after five minutes. The elder phone needs to sync its schedule while online before local alarms can run offline.
- Family screens receive live updates and local notifications while the family app is open.
- Remote notifications to a closed family app require Firebase Cloud Messaging, a matching Firebase app configuration in the family APK, a phone with Google Play services, and a private Firebase service-account credential stored in Supabase Vault. The shared Supabase backend now has the credential and scheduled dispatcher configured, but end-to-end push has not yet been verified on target phones.
- Android can delay alarms if notification or exact-alarm permission is denied, battery optimization restricts the app, or the selected text-to-speech voice is missing. Device-specific settings vary, including on Huawei phones. Verify behavior on each target phone.

## Supabase setup

The Android client uses Supabase Auth and Postgres. The migrations and Edge Functions are in the repository's `supabase/` directory. In your own Supabase project:

1. Apply the database migrations and deploy the `pairing` and `family-invitations` Edge Functions.
2. Enable email/password sign-in for family accounts and **Anonymous Sign-Ins** for elder phones.
3. Review all row-level security policies before inviting users. Enable CAPTCHA or Turnstile protection for anonymous sign-ups before public service use.
4. Configure the client in `lib/main.dart` with that project's Supabase URL and publishable key. The publishable key is intended for client apps; never put a service-role key in Android code.

The app stores health-related information in the configured Supabase project. Use a project you control and follow applicable privacy requirements before real-world use.

## Firebase Cloud Messaging setup

To enable remote family push for your own project:

1. Create a Firebase project and register an Android app with package `org.medicinebuddy.medicine_buddy`.
2. Enable the Firebase Cloud Messaging HTTP v1 API and create a dedicated service account with the Firebase Cloud Messaging Admin role.
3. Copy `firebase-config.example.json` to `firebase-config.json` and fill in the Firebase Android API key, app ID, sender ID, and project ID.
4. In Supabase Vault, store the complete service-account JSON as `medicine_buddy_fcm_service_account`. Keep its private key out of the app, source control, SQL migrations, and chat.
5. Deploy the `family-push` Edge Function and its migration after reviewing the function and scheduled job configuration.
6. Build with `--dart-define-from-file=firebase-config.json`.

The real `firebase-config.json` and `google-services.json` are ignored by Git. Firebase Android push also requires Google Play services.

## Build on Windows

Install Flutter, Android Studio with the Android SDK, and a compatible JDK. From PowerShell:

```powershell
Set-Location android_app
flutter pub get
flutter run
flutter build apk --release
```

To build with Firebase client values:

```powershell
Copy-Item firebase-config.example.json firebase-config.json
# Fill firebase-config.json, then:
flutter build apk --release --dart-define-from-file=firebase-config.json
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk`. A locally built APK is for testing and is not a Play Store release.

## Safety note

The app records what a family enters; it does not identify medicines, recommend or calculate doses, or confirm ingestion. Confirm all details against the current prescription or pharmacy label. Do not rely on it for emergency alerts or as a substitute for medical advice.
