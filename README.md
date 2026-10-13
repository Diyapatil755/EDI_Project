# Secure Employee Portal: Database Authorization, 2FA & Single-Device Enforcement

This project implements enterprise-grade zero-trust authentication with:
1. **Database-Backed Access Authorization**: Login IDs and passwords are strictly valid **only for a certain amount of pre-authorized personnel** stored in the Firebase Firestore database (`attendance-demo-1317e`).
2. **Organization Seat Capacity Limit**: Enforces a strict quota on the total number of active users (e.g., 5 or 10 authorized staff seats).
3. **SMS Two-Factor Authentication (2FA)** using Firebase Phone Authentication.
4. **Strict 1-Device Lock Policy** allowing an employee account to be accessed from **only 1 authorized device** at any time.
5. **Cloud Firestore Integration** for real-time authorization tracking, audit logs, and instant session revocation.
6. **Modern UI/UX Design System** featuring glassmorphism, responsive status cards, and interactive wizard steps.

---

## 🚀 Key Features

### 1. Database-Enforced Access Authorization ("Certain Amount of People")
- **Firebase Database as Single Source of Truth:** Login ID validity is controlled by Cloud Firestore (`employees` and `authorized_employees` collections).
- **Access Denial for Unauthorized IDs:** Any attempt to log in with an ID not in the authorized database (e.g. `EMP-9999`) is **strictly rejected** with an explicit "Access Denied: Account Not Authorized" screen and session termination.
- **Organization Capacity Cap:** Enforces a maximum seat limit (e.g. 5 seats). Any attempt to exceed the allocated amount of people is blocked with "Access Denied: Seat Capacity Reached".
- **Real-Time Revocation:** If an administrator revokes an employee's authorization in Firestore (`isAuthorized: false`), the live Firestore snapshot listener immediately kicks the user out of active dashboard sessions.
- **Roster & Capacity Inspector:** Interactive UI modal allowing users to inspect the list of pre-approved accounts and allocated seats directly from the portal.
- **Management CLI:** `node manage-access.js` allows administrators to list authorized personnel, expand capacity (`set-cap`), add employees, and revoke access.

### 2. Two-Factor Authentication (SMS OTP)
- **Step 1:** Employee enters Email & Password -> Verified against Firebase Auth & Firestore database.
- **Step 2:** Hardware policy validation check.
- **Step 3:** 6-digit SMS verification code is sent via Firebase Phone Authentication (`PhoneAuthProvider` + `RecaptchaVerifier`).
- **Session Security Token:** Protects [`app.html`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/app.html) so it cannot be accessed without completing 2FA.

### 3. Strict 1-Device Access Restriction
- **Persistent Hardware/Browser Fingerprint:** Generates and maintains a unique `deviceId` alongside OS and browser metadata (`Windows PC (Chrome)`, etc.).
- **Account Device Binding:** The first device the employee logs into is permanently bound to their Firestore account record (`boundDeviceId`).
- **Secondary Device Blocking:** If an attempt is made to log into the account from another device, browser, or Incognito profile:
  - Access is **strictly denied** with a dedicated security screen displaying the registered device info versus the unauthorized device.
  - The Firebase session is immediately terminated (`signOut`).
- **Unbind / Reset Capability:** Employees can release their registered device directly from their dashboard to authorize a new replacement device.

---

## 🛠️ Firebase Console Configuration

To use SMS Phone Authentication and Cloud Firestore, make sure these two services are enabled in your [Firebase Console](https://console.firebase.google.com/project/attendance-demo-1317e):

### 1. Enable Phone Authentication
1. Go to **Authentication** &rarr; **Sign-in method**.
2. Click **Add new provider** (or select **Phone**).
3. Toggle **Enable**.
4. *(Recommended for testing without SMS fees)*: Scroll to **Phone numbers for testing**:
   - Add Phone Number: `+1 650-555-1234`
   - Test Verification Code: `123456`
   *(There is a 1-click autofill button directly on the login screen for this test number!)*

### 2. Enable Cloud Firestore
1. Go to **Firestore Database** in the left menu.
2. Click **Create database**.
3. Select your location and choose **Start in test mode** (allows read/write during development):
   ```javascript
   rules_version = '2';
   service cloud.firestore {
     match /databases/{database}/documents {
       match /users/{userId} {
         allow read, write: if request.auth != null;
       }
     }
   }
   ```
4. Click **Create**.

---

## 🧪 How to Test Single-Device Enforcement

1. **Device 1 (Primary Authorized Device):**
   - Open [`index.html`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/index.html).
   - Enter your employee email & password.
   - Complete the SMS 2FA step (use your phone number or the demo test number `+1 650-555-1234` with code `123456`).
   - You will enter the dashboard on [`app.html`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/app.html) with your device bound.

2. **Device 2 (Simulating Unauthorized Device):**
   - Open a **New Incognito / Private Window** (or open another browser like Microsoft Edge or Firefox).
   - Navigate to `index.html`.
   - Enter the same employee email & password.
   - **Result:** You will immediately see the **Access Denied: Unauthorized Device** screen, blocking login and displaying the registered device details!

3. **Transferring to a New Device:**
   - In Device 1's dashboard, click **"Unbind / Reset Current Device"**.
   - Confirm the unbind prompt.
   - Device 2 can now successfully log in and become the newly authorized device!

---

## 📂 Unified Project Architecture

- [`index.html`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/index.html): Enterprise 3-step authentication portal (Credentials &rarr; Device validation &rarr; SMS 2FA).
- [`app.html`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/app.html): Employee security dashboard with 2FA status, live device telemetry, unbind modal, and real-time Firestore session listener.
- [`security-service.js`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/security-service.js): Hardware fingerprinting, 1-Device policy check, binding/unbinding logic, and 2FA session token management.
- [`firebase-config.js`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/firebase-config.js): Modular Firebase v12 configuration (`attendance-demo-1317e`).
- [`styles.css`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/styles.css): Enterprise dark glassmorphism design system.
- [`EDI_Project/`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/EDI_Project/): Smart Attendance System Flutter mobile & web app frontend with geofence, liveness challenge, and ledger anchors.

---

## 🏃‍♂️ How to Run

### Option 1: Running the Web Authentication Portal & Dashboard

Google Firebase Phone Authentication & invisible reCAPTCHA require an HTTP/HTTPS origin (e.g. `http://localhost:3000`).

1. Open PowerShell / Command Prompt in this folder:
   ```powershell
   # Using Node.js (Recommended - zero dependency):
   node server.js
   # or
   npm start
   ```
2. Open your browser and navigate to:
   [http://localhost:3000](http://localhost:3000) (or `http://localhost:3000/index.html`)

3. **Login with Demo Credentials**:
   - Employee ID: `EMP-0417@vit.edu` (or click the quick-fill pill **EMP-0417**)
   - Password: `vit123456` (or any existing Firebase user password)
   - Test Phone: `+1 650-555-1234`
   - Test OTP PIN: `123456`

---

### Option 2: Running the Flutter Frontend (`EDI_Project`)

The Flutter application provides the mobile attendance interface with geofencing, face liveness, and ledger history:

1. **Prerequisite**: Ensure Flutter SDK is installed and added to your system `PATH`.
   - Download Flutter SDK: [https://docs.flutter.dev/get-started/install/windows/mobile](https://docs.flutter.dev/get-started/install/windows/mobile)
   - Verify installation:
     ```powershell
     flutter doctor
     ```

2. **Navigate into the frontend project folder**:
   ```powershell
   cd EDI_Project
   ```

3. **Install dependencies**:
   ```powershell
   flutter pub get
   ```

4. **Launch the application**:
   - On Google Chrome (Web):
     ```powershell
     flutter run -d chrome
     ```
   - On Connected Android device or emulator:
     ```powershell
     flutter run
     ```
   - On Windows Desktop:
     ```powershell
     flutter run -d windows
     ```

Both the Web portal and the Flutter app share the exact same Firebase backend project (`attendance-demo-1317e`) and synchronized Firestore schemas (`employees` & `users`), enabling cross-platform single-device validation!

