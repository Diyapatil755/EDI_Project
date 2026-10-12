# Secure Employee Portal: 2FA & Single-Device Enforcement

This project implements enterprise-grade authentication with:
1. **SMS Two-Factor Authentication (2FA)** using Firebase Phone Authentication.
2. **Strict 1-Device Lock Policy** allowing an employee account to be accessed from **only 1 authorized device** at any time.
3. **Cloud Firestore Integration** for real-time device authorization tracking, audit logs, and instant session revocation.
4. **Modern UI/UX Design System** featuring glassmorphism, responsive status cards, and interactive wizard steps.

---

## 🚀 Key Features

### 1. Two-Factor Authentication (SMS OTP)
- **Step 1:** Employee enters Email & Password.
- **Step 2:** Device policy validation check.
- **Step 3:** 6-digit SMS verification code is sent via Firebase Phone Authentication (`PhoneAuthProvider` + `RecaptchaVerifier`).
- **First-time Onboarding:** Allows employee to register their mobile number.
- **Subsequent Logins:** Automatically dispatches OTP to the registered phone number.
- **Session Security Token:** Protects [`app.html`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/app.html) so it cannot be accessed without completing 2FA.

### 2. Strict 1-Device Access Restriction
- **Persistent Hardware/Browser Fingerprint:** Generates and maintains a unique `deviceId` alongside OS and browser metadata (`Windows PC (Chrome)`, etc.).
- **Account Device Binding:** The first device the employee logs into is permanently bound to their Firestore account record (`boundDeviceId`).
- **Secondary Device Blocking:** If an attempt is made to log into the account from another device, browser, or Incognito profile:
  - Access is **strictly denied** with a dedicated security screen displaying the registered device info versus the unauthorized device.
  - The Firebase session is immediately terminated (`signOut`).
- **Real-Time Revocation:** [`app.html`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/app.html) listens to Firestore in real time; if an account's device authorization changes, any active dashboard session terminates instantly.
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

## 📂 Project Architecture

- [`index.html`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/index.html): 3-step authentication portal (Credentials &rarr; Device validation &rarr; SMS 2FA).
- [`app.html`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/app.html): Employee application dashboard with 2FA status, device management, and real-time security listener.
- [`security-service.js`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/security-service.js): Device fingerprinting, Strict 1-Device policy check, binding/unbinding logic, and 2FA session token management.
- [`firebase-config.js`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/firebase-config.js): Modular Firebase v12 configuration.
- [`styles.css`](file:///c:/Users/LENOVO/OneDrive/Desktop/Projects-Assignments/EDI/employee-auth-test/styles.css): Enterprise dark glassmorphism design system.
