# Medicine Buddy

Medicine Buddy is an open-source Android reminder app for families helping an elder keep track of medicines. Families enter the medicine and schedule from the current prescription or pharmacy label. The elder sees a simple daily list and records each dose as **Taken** or **Not taken**.

The app is an early community testing project. Reminder delivery depends on Android permissions and device battery settings. The shared Supabase backend now has its Firebase sender credential in Vault; end-to-end family push still needs a Firebase-configured family APK and a phone with Google Play services, and has not yet been verified on target devices. Do not rely on this app for emergency alerts or as a replacement for a clinician or pharmacist.

## Features

- Family sign-in with email and password; family role stays selected on the device.
- Multiple elder profiles, each with its own Elder ID.
- Elder phone access through a family-approved, short-lived one-time pairing code.
- Medicine schedules with dose text, instructions, days, and optional start/end dates.
- Large, simple elder view in English, Sinhala, and Tamil.
- Local reminders on the elder phone, repeated once per minute during the first five minutes after a scheduled dose.
- Dose history, stock tracking, and queued updates when an elder phone reconnects.
- Optional camera scan for Latin-script packaging text; suggestions must be checked before saving.

## Try the Android app

Install Flutter, Android Studio with the Android SDK, and a compatible JDK. Then open PowerShell or a terminal in `android_app` and run:

```sh
flutter pub get
flutter run
```

To create a sideloadable APK:

```sh
flutter build apk --release
```

The output is `android_app/build/app/outputs/flutter-apk/app-release.apk`. A locally built APK is for testing and is not a Play Store release.

## Backend setup

The app uses Supabase for family accounts, elder profiles, schedules, pairing, and dose history. SQL migrations are in [`supabase/migrations`](supabase/migrations); Edge Functions are in [`supabase/functions`](supabase/functions). To run your own instance, create a Supabase project, apply the migrations, deploy the functions, configure email/password and anonymous sign-in, and point the app to that project. Review the row-level security policies before inviting real users.

For elder access, enable **Anonymous Sign-Ins** in Supabase Authentication settings. Family members use email/password accounts. Anonymous sign-up protection such as CAPTCHA or Turnstile should be configured before offering a public hosted service.

## Family push notifications

Elder alarms are local Android notifications. Family push alerts require Firebase Cloud Messaging and a private Firebase service-account credential stored in Supabase Vault. The service-account key must never be committed to this repository or included in the Android app. See [`android_app/README.md`](android_app/README.md) for setup steps.

For your own deployment, until the backend and family APK are configured with your Firebase project, missed-dose records are created by the backend but remote FCM delivery to a closed family app is unavailable. Android can also delay alarms when notifications or exact alarms are denied, or when the phone restricts background activity. The elder phone needs to sync its schedule while online before local reminders can run offline.

## Safety and privacy

Medicine Buddy records what a family enters. It does not identify medicines, recommend treatment, calculate doses, or verify that a dose was taken. Confirm all medicine names and instructions against the current prescription or pharmacy label. Camera text recognition is an aid and can be wrong; Sinhala or Tamil-only labels may need manual entry.

Sinhala and Tamil safety wording is a first pass and needs review by fluent speakers. The app stores health-related information in the configured Supabase project; use a project you control and follow applicable privacy requirements before real-world use. The OCR recognition SDK is provided by Google ML Kit and is not open source.

## Project layout

- `android_app/` — Flutter Android client and build instructions.
- `supabase/migrations/` — database schema, access policies, and scheduled jobs.
- `supabase/functions/` — pairing, caregiver invitations, and family push dispatch.
- `LICENSE` — MIT license.

## License

MIT. See [LICENSE](LICENSE).
