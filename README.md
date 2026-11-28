# TSMA Attendance

Phase 1 for The School of Martial Arts. One Flutter project provides the student console and the administrator console that authorized teachers share.

## Live project and maintenance

- [TSMA web app](https://tsma-attendance.web.app) runs on Firebase Hosting. [Android test APK](https://tsma-android-download.onrender.com/TSMA.apk) is hosted on Render. Both are available with the development laptop off.
- The Firebase project is `tsma-attendance` on Spark. Firestore stores live profiles and attendance. Firebase Authentication manages accounts. [Firebase Console](https://console.firebase.google.com/project/tsma-attendance/overview)
- The account backend runs on Render from the private GitHub repo `udaydm16-cmd/tsma-student-accounts`. Render holds its private Firebase and Gmail credentials. The deployed APK is a signed test build. Keep the Android signing key and access to Firebase, Render, and GitHub for future updates.
- Use student self-signup for the current rollout. Each applicant signs up with a unique email, receives an automatic verification link, and submits a profile. In **Admin → Approvals**, use **Accept** or **Decline** and confirm the decision. Applicants with an original ID below TSMA-700 enter it with their original joining date. New students leave the ID blank and choose today’s date in India. Students choose their belt, which defaults to White. The admin verifies returning IDs against school records and can correct the submitted belt on acceptance. Approval reserves the original ID if available or allocates the next new ID starting at TSMA-700. Declined applications keep their decision status without receiving an ID. The legacy roster importer is optional.
- Pilot checks still open at handover are real inbox verification for a signup, approval and ID assignment for new and returning test profiles, and a real attendance mark at the venue during an open window. Confirm the mark and report downloads in the admin console.

### Publish an update

Run the commands from the TSMA Attendance folder in the VS Code terminal.

```sh
flutter build web --dart-define-from-file=firebase.local.json --dart-define=TSMA_STUDENT_ACCOUNT_URL=https://tsma-student-accounts.onrender.com --output=build/site
npx firebase deploy --only hosting --public build/site --project tsma-attendance --config firebase.phone-preview.json
```

Deploy Firestore rules and indexes separately when they change. To release backend changes, sync the relevant server scripts and dependencies to the private repo, verify the Render deploy, and check its `/health` endpoint. In Render, set `TSMA_FIREBASE_SERVICE_ACCOUNT_JSON` as a private environment variable. If replacing that key, verify live backend access with the replacement before retiring the old key. As of this handover, Render still uses its original key and the replacement saved locally has not been deployed.

For Android updates, use the Android build configuration below, increment the build number, sign with the same key used for the previous build, and publish the verified APK to the approved download host. Share the new URL after checking it. Spark Hosting rejected the APK, so keep the APK outside the web deploy directory.

## Run locally in VS Code

Install Flutter (tested with 3.50.1) and its VS Code extension, Node.js 22 or later, Java 21 or later, and Chrome or an Android emulator. In this folder, run:

```sh
npm ci
flutter pub get
npm run emulators
```

Then select **TSMA • Local Firebase (Chrome)** in Run and Debug. For Android, select a running Android emulator in the VS Code device picker and launch **TSMA • Local Firebase (Android emulator)**. This uses the isolated Firebase project `demo-tsma`. On Android emulator, `10.0.2.2` maps to the workstation. On web, use localhost for browser location access.

To exercise the admin workflow, create a local Auth account in the Firebase Emulator UI at http://localhost:4000. Sign in to the app, send the verification email, open the verification URL printed in the emulator terminal and refresh verification in the app. In a second terminal, run the bootstrap with its exact email:

```sh
export FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099
export FIRESTORE_EMULATOR_HOST=127.0.0.1:8080
npm run admin -- --project demo-tsma --email "$ADMIN_EMAIL" --operator "$OPERATOR_EMAIL" --apply
```

Sign in as the admin, set your test venue using the owner command below, then open **Schedule** and change the hours for today's local testing window. Use the browser's Sensors panel or Android emulator location controls to supply a nearby position during a local test. Create a separate student through the app, verify its email using the emulator terminal, submit its profile, and approve it through the admin account. Separate browser profiles let you operate both consoles at once. The local emulators start with an empty database.

Run checks with `flutter analyze`, `flutter test`, `flutter build web --dart-define=FIREBASE_EMULATORS=true`, and `npm test`. Stop any running emulators first so the test runner can use the same ports. The emulator checks use isolated, temporary fixtures.

## Connect a live Spark project

For a first connection, register the Web app and use **TSMA • Live Firebase (Chrome)** in VS Code. Sign the Firebase CLI in through **Terminal → Run Task → Firebase: Sign in**. Complete Google sign-in in the browser that opens. Wait for the terminal to confirm the login. With the project ID available, `npm run configure-web -- --project "$TSMA_PROJECT_ID"` retrieves the registered Web app configuration and creates the ignored `firebase.local.json`. If there are multiple Web apps, pass the intended `--app-id` as well. This command only reads Firebase configuration.

1. In the [Firebase Console](https://console.firebase.google.com/), create or select TSMA's Spark project, enable email/password Authentication, and create the default Cloud Firestore Standard edition database in its intended permanent region. Keep the database private. Use a TSMA-controlled project.
2. Register an app for each platform being released. The current Android application ID is `org.tsma.tsma_attendance` and the iOS bundle ID is `org.tsma.tsmaAttendance`. Copy `firebase.local.example.json` to `firebase.local.json` for each build and fill in the matching platform's Firebase app ID, API key, messaging sender ID, project ID, auth domain, and iOS bundle ID if applicable. For web, authorize the app domain in Authentication, then serve it over HTTPS for browser location access. Firebase client configuration is distinct from operator credentials.
3. Use a Firebase CLI account authorized to deploy to the chosen project. From this folder, run `npx firebase login`, then `npx firebase deploy --only firestore:rules,firestore:indexes --project "$TSMA_PROJECT_ID"`. Wait for indexing to finish before testing queries.
4. Create the first admin's email/password account in Firebase Authentication and let the admin set their password through the app's reset link. Ask them to verify their inbox in the app. Use the script below to grant access. If you provision additional admins, repeat with their own verified accounts. Use `--revoke --apply` to remove someone, leaving at least one role in place.
5. Configure the actual venue using the owner command below and test on-site on a physical device. Confirm Firebase's verification and reset email delivery, a real attendance mark during an authorized test window, and both report downloads before distribution.

Use `flutter run --dart-define-from-file=firebase.local.json` to test the configured app. For a release build, use the matching `flutter build` command with the same defines and set up release signing for mobile. Android release signing reads an optional private `android/key.properties` with `storeFile`, `storePassword`, `keyAlias`, and `keyPassword`. Configure iOS signing in Xcode and use `BYPASS_PERMISSION_LOCATION_ALWAYS=1 flutter build ipa --dart-define-from-file=firebase.ios.local.json` so the location plugin builds with foreground permission only. The project relies on Firestore and email/password Auth. Monthly files are generated on the administrator's device. Firebase Spark quotas and terms apply. If onboarding a large roster, stagger password setup across days so reset emails stay within the Spark quota. [Firebase Authentication limits](https://firebase.google.com/docs/auth/limits)

## Build the Android test APK

On this workstation the Android SDK is in `.tsma-tools/android-sdk`. Choose **TSMA • Live Firebase (Android)** in VS Code for an attached device. To rebuild the ARM64 test APK for distribution, replace the example build number with one higher than the last release.

```sh
flutter build apk --release --target-platform android-arm64 --build-number 2020 --dart-define-from-file=firebase.android.local.json --dart-define=TSMA_STUDENT_ACCOUNT_URL=https://tsma-student-accounts.onrender.com
APK_SIGNER=.tsma-tools/android-sdk/build-tools/36.0.0/apksigner
"$APK_SIGNER" sign --ks "$HOME/.android/debug.keystore" --ks-key-alias androiddebugkey --out build/TSMA-Android-test.apk build/app/outputs/flutter-apk/app-release.apk
"$APK_SIGNER" verify build/TSMA-Android-test.apk
```

These steps assume `android/key.properties` is absent, as it was for the published test APK. Keep a private backup of the same test keystore to let current testers install an update over their existing app. Use a dedicated release key for a production distribution.

## Test on an iPhone in Safari

The same TSMA student account works in the Android app and the HTTPS web preview. Open the preview in Safari and allow precise location when marking attendance. It uses the live attendance window and geofence.

To rebuild the temporary preview from the VS Code terminal:

```sh
flutter build web --dart-define-from-file=firebase.local.json --dart-define=TSMA_PHONE_PREVIEW=true --output=build/phone-preview
npm exec -- firebase hosting:channel:deploy iphone-test --expires 7d --project tsma-attendance --config firebase.phone-preview.json --no-authorized-domains
```

## Bootstrap and import

Run the owner scripts from a trusted workstation with Application Default Credentials and permission to administer Firebase Authentication and Firestore in the selected project. Use an authorized service account. If using a service-account key, download it from Firebase Project settings → Service accounts and set `GOOGLE_APPLICATION_CREDENTIALS` to its local path. Keep the key outside this folder, Git, the Flutter build and shared messages. [Firebase Admin SDK setup](https://firebase.google.com/docs/admin/setup) For live operations, unset both emulator variables. The scripts require an explicit project ID and default to dry runs. Use the accountable operator's email in the audit field.

```sh
npm run admin -- --project "$TSMA_PROJECT_ID" --email "$ADMIN_EMAIL" --operator "$OPERATOR_EMAIL"
npm run admin -- --project "$TSMA_PROJECT_ID" --email "$ADMIN_EMAIL" --operator "$OPERATOR_EMAIL" --apply
npm run import-roster -- --project "$TSMA_PROJECT_ID" --operator "$OPERATOR_EMAIL" --file "$ROSTER_PATH"
npm run import-roster -- --project "$TSMA_PROJECT_ID" --operator "$OPERATOR_EMAIL" --file "$ROSTER_PATH" --apply
```

The roster is a JSON array of objects with four required string fields, `id`, `name`, `email`, and `phone`, plus an optional `belt` field. Missing belts default to White. Brown grades import as Brown. Verify each unique email against the actual student or guardian before importing. Parent and child accounts can share a phone number. Each account needs its own email inbox or deliverable address. Existing IDs keep their exact spelling, case, and leading zeros. Standard IDs in the form `TSMA-<positive integer>` move the counter beyond that number. If the first generated ID should start at a particular number because of a different legacy format, pass `--start-after <last number>` during initial bootstrap.

For the existing TSMA roster, add `--existing-tsma` to the import command. The importer accepts numeric roll numbers as strings, adds the `TSMA-` prefix, pads to at least three digits, and assigns White regardless of the workbook's belt column. Without the shared-email option below, the importer requires a unique email and a valid phone number per row.

New applicants choose Weekend or Full-time and provide a reason for joining. Admins see both fields before approval. Applicants choose their joining date in the form. During approval, review that date, verify any existing TSMA ID, and confirm or correct the submitted belt. The applicant keeps their chosen password. To correct or add a date later, open **Students** and choose **Edit joining date** or **Set joining date**. In **Attendance**, choose a month and select **View new students PDF** to preview students by actual joining date in India Standard Time. For older self-signup records without a joining date, the report uses their approval date. For imported roster records, set a joining date to include them in the report.

The importer preflights validations and conflicts, then commits each student's profile, unique reservation and audit record together. It can resume an interrupted import with the same input. It stops on conflicting records, including an email already attached to another Auth account. Imported users select **Set or reset password** in the app, then verify their email if needed. The script generates an unknown random password for each account and never returns it.

## Student ID sign-in and shared parent email

Start the account server with `node scripts/student-account-server.mjs`. Configure its secret environment with Firebase Application Default Credentials and the Gmail OAuth client and send-only refresh grant. The server reads `TSMA_FIREBASE_PROJECT`, `TSMA_FIREBASE_API_KEY`, `TSMA_GMAIL_SENDER`, `TSMA_GMAIL_CLIENT_ID`, `TSMA_GMAIL_CLIENT_SECRET`, and `TSMA_GMAIL_REFRESH_TOKEN`. Add exact browser origins with `TSMA_ALLOWED_ORIGINS` if supporting web sign-in. Set the app's `TSMA_STUDENT_ACCOUNT_URL` Dart define to the HTTPS service URL.

Use `--existing-tsma --student-id-login` for the shared-email roster importer. Each roll number gets its own Firebase login account and a random initial password. The importer stores the parent email on the student's profile and leaves profiles with no email in contact verification. The importer does not send invitations. Families use **Set up or reset password → TSMA ID** to request a private link. For students awaiting contact verification, a verified TSMA admin opens **Students → Verify email and phone** after confirming the student's identity.

The current signup form still uses Firebase email signup. Shared parent addresses are supported for imported student accounts. The server and client must be tested together before rollout. Run `npm test` to test HTTP sign-in, password reset and admin contact verification against demo Firebase emulators.

## Change the training venue

The app reads the venue from Firestore. The training location is maintained from the project configuration, and app admins edit class and attendance hours through **Schedule**. The Schedule screen automatically opens on today in India Standard Time. Use **Change today’s schedule** or **Change another day’s schedule** to set an exception.

Edit `config/venue.json` and preview it with `npm run venue -- --project "$TSMA_PROJECT_ID" --operator "$OPERATOR_EMAIL"`. After confirming you want to change where attendance is accepted, repeat with `--apply --confirm-venue-change`. The owner command uses the credentials described above.

## Belt promotions

The student console shows the current belt. In **Students**, **Promote** advances exactly one belt after confirmation. The order is White, Junior Yellow, Senior Yellow, Orange, Green, Blue, Brown, then Black.

The Black Belt promotion closes student access and attendance writes immediately. Staff access requires a separate grant. To also disable the Firebase Authentication password sign-in, a project owner with Admin SDK credentials can run `npm run disable-graduate -- --project "$TSMA_PROJECT_ID" --email "$GRADUATE_EMAIL" --apply`. This command checks the graduated profile and refuses to disable an existing staff account.

## Attendance and reports

In **Admin → Students → Manual attendance**, tick an active student to mark them present for today's scheduled class in India. The same record appears on the student dashboard, in the admin reports, and in future PDF and Excel exports. The checklist shows students marked by either method and requires no device location.

Tap a name in **Students** to open that student's attendance profile. Students can open their own profile chart from **My attendance chart**. The chart shows classes present this month by week or across the last three or six calendar months.


| Day | Class (IST) | Attendance (IST) |
| --- | --- | --- |
| Tuesday, Thursday, Saturday | 06:00–07:30 | 07:30–08:30 |
| Sunday | 06:30–09:30 | 08:30–11:00 |

Firestore uses its own clock in Asia/Kolkata. Windows include the opening time and exclude the closing time. Admins can cancel, replace, or restore the schedule on a particular date. One session is supported per IST calendar day. The attendance record key combines that date with the signed-in student's UID. The server only permits creation, so duplicate writes and later edits are denied.

Students share one current location fix when they mark attendance. Firestore enforces coordinate ranges and a conservative distance estimate, including reported accuracy, against the configured radius. This can reject some fixes near the edge, so test the radius on actual devices at the venue. The mobile plugin rejects fixes flagged by the platform as mocked. Device location remains a client assertion; a modified client can fabricate it. Store access is limited to the student and authorized administrators. Review who can access that data and establish retention and consent practices before collecting live location.

Administrative approval, venue and schedule changes, role grants/revocations, and roster imports produce audit records. Monthly attendance shows marks per session and roster status for students eligible on each date. A later schedule correction can change the displayed expected roster for that date. Recorded marks remain visible. In **Attendance**, open **View attendance PDF** or **View new students PDF** to read the report in the app. Use the download icon in the preview to save a copy. **Export Excel** saves the editable workbook. Admin attendance exports include date, student ID, name, status and time, with a daily summary. XLSX supports Unicode names. The bundled PDF font should be checked against real roster scripts before distributing PDFs, particularly Indic scripts.

Key implementation files are `firestore.rules`, `lib/backend.dart`, `lib/admin.dart`, `lib/reports.dart`, and the scripts in `scripts/`.
