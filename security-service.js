// Security & Access Control Service
// Enforces:
// 1. Database-Backed Authorized Personnel Whitelist & Seat Capacity ("Certain Amount of People")
// 2. Strict 1-Device Hardware Policy & Device Fingerprinting
// 3. SMS 2FA Tokens & Instant Firestore Revocation

import { db, doc, getDoc, setDoc, updateDoc, deleteField } from "./firebase-config.js";

const DEVICE_STORAGE_KEY = "employee_secure_device_id";
const LOCAL_BINDING_PREFIX = "device_binding_";
const SESSION_2FA_PREFIX = "session_2fa_";
const CAPACITY_STORAGE_KEY = "organization_access_capacity";

/**
 * Pre-Authorized Organization Employee Directory
 * Used to validate against Firestore database records and enforce
 * that access is only valid for a certain amount of designated people.
 */
export const DEFAULT_AUTHORIZED_ROSTER = [
    {
        employeeId: "1251080283",
        email: "miheer.1251080283@vit.edu",
        fullName: "Miheer",
        department: "IoT & Embedded Systems Lab",
        role: "Project Owner / Lead Developer",
        phone: "+16505551234",
        uidPrefix: "11c1PiUU4nXjgOtz5mEF8GX",
        isAuthorized: true,
        status: "ACTIVE",
        seatNumber: 1
    },
    {
        employeeId: "1251080030",
        email: "ronak.1251080030@vit.edu",
        fullName: "Ronak",
        department: "IoT & Embedded Systems Lab",
        role: "Core Systems Engineer",
        phone: "+919876543211",
        uidPrefix: "WNIXrxCExoUQyNlgePt3K4",
        isAuthorized: true,
        status: "ACTIVE",
        seatNumber: 2
    },
    {
        employeeId: "SLUSHGREEN18",
        email: "slushgreen18@gmail.com",
        fullName: "slushgreen18",
        department: "Systems & Security Administration",
        role: "System Administrator / QA",
        phone: "+919876543210",
        uidPrefix: "l3nzVzOsw9haLZrxx8lzMK",
        isAuthorized: true,
        status: "ACTIVE",
        seatNumber: 3
    }
];

export const DEFAULT_MAX_USERS = 3;

/**
 * Normalizes user input (email or employee ID) to standard identifier
 */
export function normalizeEmployeeId(identifier) {
    if (!identifier) return "";
    const clean = identifier.trim().toLowerCase();
    if (clean === "miheer.1251080283" || clean === "miheer.1251080283@vit.edu") return "1251080283";
    if (clean === "ronak.1251080030" || clean === "ronak.1251080030@vit.edu") return "1251080030";
    if (clean === "slushgreen18" || clean === "slushgreen18@gmail.com") return "SLUSHGREEN18";
    const prefix = clean.includes("@") ? clean.split("@")[0] : clean;
    return prefix.toUpperCase();
}

/**
 * Normalizes input to exact registered Firebase corporate/personal email address
 */
export function normalizeEmployeeEmail(identifier) {
    if (!identifier) return "";
    const clean = identifier.trim().toLowerCase();
    if (clean.includes("@")) return clean;
    if (clean === "slushgreen18") return "slushgreen18@gmail.com";
    if (clean === "1251080283" || clean === "miheer") return "miheer.1251080283@vit.edu";
    if (clean === "1251080030" || clean === "ronak") return "ronak.1251080030@vit.edu";
    return `${clean}@vit.edu`;
}

/**
 * Retrieves or generates a persistent device fingerprint
 */
export function getOrCreateDeviceId() {
    let deviceId = localStorage.getItem(DEVICE_STORAGE_KEY);
    if (!deviceId) {
        const rand = Math.random().toString(36).substring(2, 10).toUpperCase();
        deviceId = `DEV-${rand}-${Date.now().toString(36).toUpperCase()}`;
        localStorage.setItem(DEVICE_STORAGE_KEY, deviceId);
    }
    return deviceId;
}

/**
 * Detects device platform and browser info
 */
export function getDeviceName() {
    const ua = navigator.userAgent;
    let os = "Desktop Device";
    let browser = "Browser";

    if (/Windows/i.test(ua)) os = "Windows PC";
    else if (/Macintosh|Mac OS X/i.test(ua)) os = "macOS";
    else if (/Linux/i.test(ua)) os = "Linux";
    else if (/Android/i.test(ua)) os = "Android";
    else if (/iPhone|iPad/i.test(ua)) os = "iOS";

    if (/Edg\//i.test(ua)) browser = "Edge";
    else if (/Chrome\//i.test(ua)) browser = "Chrome";
    else if (/Safari\//i.test(ua)) browser = "Safari";
    else if (/Firefox\//i.test(ua)) browser = "Firefox";

    return `${os} (${browser})`;
}

/**
 * Masks phone numbers for secure UI display (e.g., +91******3210)
 */
export function maskPhoneNumber(phone) {
    if (!phone) return "Not Configured";
    const clean = phone.replace(/\s+/g, "");
    if (clean.length <= 4) return clean;
    return clean.substring(0, clean.length - 4).replace(/[0-9]/g, "*") + clean.substring(clean.length - 4);
}

/**
 * Retrieves the maximum allowed user capacity from Firestore or local storage.
 * Enforces the "certain amount of people" ceiling.
 */
export async function getAccessPolicy() {
    let maxUsers = DEFAULT_MAX_USERS;
    let organization = "VIT Pune Labs";
    let enforceWhitelist = true;

    try {
        const policySnap = await getDoc(doc(db, "config", "access_policy"));
        if (policySnap.exists()) {
            const data = policySnap.data();
            if (data.maxAllowedUsers) maxUsers = Number(data.maxAllowedUsers);
            if (data.organization) organization = data.organization;
            if (typeof data.enforceWhitelist === "boolean") enforceWhitelist = data.enforceWhitelist;
        }
    } catch (e) {
        // Fallback to local storage if Firestore rules or offline
        const localCap = localStorage.getItem(CAPACITY_STORAGE_KEY);
        if (localCap) maxUsers = Number(localCap);
    }

    return {
        maxAllowedUsers: maxUsers,
        organization,
        enforceWhitelist
    };
}

/**
 * Core Authorization Check:
 * Validates that the login ID belongs to an authorized employee registered in the Firebase database
 * and that the capacity limit ("certain amount of people") is not exceeded.
 */
export async function checkUserAuthorization(uid, emailOrIdentifier) {
    const policy = await getAccessPolicy();
    const empId = normalizeEmployeeId(emailOrIdentifier);
    const email = normalizeEmployeeEmail(emailOrIdentifier);

    let dbData = null;

    // 1. Try reading user's profile from Firestore 'employees/{uid}'
    try {
        if (uid) {
            const empSnap = await getDoc(doc(db, "employees", uid));
            if (empSnap.exists()) {
                dbData = empSnap.data();
            }
        }
    } catch (err) {
        console.warn("Firestore employees query note:", err);
    }

    // 2. Try fallback 'users/{uid}'
    if (!dbData && uid) {
        try {
            const userSnap = await getDoc(doc(db, "users", uid));
            if (userSnap.exists()) {
                dbData = userSnap.data();
            }
        } catch (e) {}
    }

    // 3. Try 'authorized_employees/{empId}' in Firestore
    if (!dbData && empId) {
        try {
            const authSnap = await getDoc(doc(db, "authorized_employees", empId));
            if (authSnap.exists()) {
                dbData = authSnap.data();
            }
        } catch (e) {}
    }

    // Check if account was explicitly revoked in database
    if (dbData && (dbData.isAuthorized === false || dbData.status === "REVOKED" || dbData.status === "INACTIVE")) {
        return {
            isAuthorized: false,
            reason: "ACCOUNT_REVOKED",
            message: "Access Denied: Account authorization has been revoked by the system administrator.",
            employeeId: empId,
            email,
            maxCapacity: policy.maxAllowedUsers
        };
    }

    // Check pre-authorized directory roster
    const rosterIndex = DEFAULT_AUTHORIZED_ROSTER.findIndex(
        (item) => item.employeeId.toUpperCase() === empId 
               || item.email.toLowerCase() === email.toLowerCase()
               || (emailOrIdentifier && item.email.toLowerCase().includes(String(emailOrIdentifier).toLowerCase()))
               || (uid && item.uidPrefix && uid.startsWith(item.uidPrefix.substring(0, 15)))
    );

    // If not found in Firestore database AND not in authorized roster: STRICT ACCESS DENIED
    if (!dbData && rosterIndex === -1) {
        return {
            isAuthorized: false,
            reason: "UNAUTHORIZED_ACCOUNT",
            message: `Access Denied: Login ID "${emailOrIdentifier}" is not registered in the authorized employee database. Access is strictly limited to pre-approved personnel.`,
            employeeId: empId,
            email,
            maxCapacity: policy.maxAllowedUsers
        };
    }

    // Verify seat allocation limit ("certain amount of people")
    const seatNumber = dbData?.seatNumber || (rosterIndex !== -1 ? rosterIndex + 1 : 1);
    if (seatNumber > policy.maxAllowedUsers) {
        return {
            isAuthorized: false,
            reason: "CAPACITY_EXCEEDED",
            message: `Access Denied: Organization user capacity reached (Limit: ${policy.maxAllowedUsers} people). Seat #${seatNumber} exceeds active license cap.`,
            employeeId: empId,
            email,
            seatNumber,
            maxCapacity: policy.maxAllowedUsers
        };
    }

    // User is pre-approved and within capacity limit!
    const effectiveData = {
        ...(rosterIndex !== -1 ? DEFAULT_AUTHORIZED_ROSTER[rosterIndex] : {}),
        ...(dbData || {}),
        employeeId: empId,
        email,
        isAuthorized: true,
        status: "ACTIVE",
        seatNumber
    };

    return {
        isAuthorized: true,
        status: "authorized",
        employeeData: effectiveData,
        employeeId: empId,
        email,
        seatNumber,
        maxCapacity: policy.maxAllowedUsers
    };
}

/**
 * Evaluates Strict 1-Device Policy against Cloud Firestore.
 * Performs authorization check FIRST: unauthorized users are blocked immediately.
 */
export async function checkDevicePolicy(uid, emailOrIdentifier = "") {
    const currentDeviceId = getOrCreateDeviceId();

    // Step A: Database Authorization Verification
    const authCheck = await checkUserAuthorization(uid, emailOrIdentifier);
    if (!authCheck.isAuthorized) {
        return {
            status: "unauthorized",
            authCheck,
            userData: null,
            boundDeviceId: null,
            boundDeviceName: null,
            currentDeviceId
        };
    }

    // Step B: Hardware Fingerprint Verification
    let userData = authCheck.employeeData;

    try {
        const empSnap = await getDoc(doc(db, "employees", uid));
        if (empSnap.exists()) {
            userData = { ...userData, ...empSnap.data() };
        } else {
            const userSnap = await getDoc(doc(db, "users", uid));
            if (userSnap.exists()) {
                userData = { ...userData, ...userSnap.data() };
            }
        }
    } catch (err) {
        console.warn("Firestore device policy read notice:", err);
    }

    // Fallback to local storage binding cache if network constrained
    if (!userData?.registeredDeviceId && !userData?.boundDeviceId) {
        try {
            const raw = localStorage.getItem(LOCAL_BINDING_PREFIX + uid);
            if (raw) {
                const cached = JSON.parse(raw);
                userData = { ...userData, ...cached };
            }
        } catch (e) {}
    }

    const boundDeviceId = userData?.registeredDeviceId || userData?.boundDeviceId;
    const boundDeviceName = userData?.registeredDeviceModel || userData?.boundDeviceName || "Authorized Terminal";

    if (!boundDeviceId) {
        return {
            status: "unbound",
            authCheck,
            userData,
            boundDeviceId: null,
            boundDeviceName: null,
            currentDeviceId
        };
    }

    if (boundDeviceId === currentDeviceId) {
        return {
            status: "authorized",
            authCheck,
            userData,
            boundDeviceId,
            boundDeviceName,
            currentDeviceId
        };
    }

    // Hardware mismatch: account locked to another device
    return {
        status: "blocked",
        authCheck,
        userData,
        boundDeviceId,
        boundDeviceName,
        currentDeviceId
    };
}

/**
 * Binds current hardware/browser to employee account in Firestore.
 * Only succeeds if the account is verified as AUTHORIZED.
 */
export async function saveDeviceBinding(uid, phoneNumber, employeeData = {}) {
    const authCheck = await checkUserAuthorization(uid, employeeData.email || employeeData.employeeId);
    if (!authCheck.isAuthorized) {
        throw new Error(authCheck.message || "Unauthorized: User not found in authorized database.");
    }

    const currentDeviceId = getOrCreateDeviceId();
    const currentDeviceName = getDeviceName();
    const timestamp = new Date().toISOString();

    const payload = {
        registeredDeviceId: currentDeviceId,
        boundDeviceId: currentDeviceId,
        registeredDeviceModel: currentDeviceName,
        boundDeviceName: currentDeviceName,
        deviceBoundAt: timestamp,
        boundAt: timestamp,
        phone: phoneNumber || null,
        phoneNumber: phoneNumber || null,
        twoFactorEnabled: true,
        isAuthorized: true,
        status: "ACTIVE",
        seatNumber: authCheck.seatNumber,
        ...authCheck.employeeData,
        ...employeeData
    };

    // Store in localStorage cache
    localStorage.setItem(LOCAL_BINDING_PREFIX + uid, JSON.stringify(payload));

    // Save to employees collection in Firestore
    try {
        await setDoc(doc(db, "employees", uid), payload, { merge: true });
    } catch (err) {
        console.warn("Firestore employees write notice:", err);
    }

    // Also mirror to users collection for cross-compatibility
    try {
        await setDoc(doc(db, "users", uid), payload, { merge: true });
    } catch (err) {
        console.warn("Firestore users write notice:", err);
    }

    return payload;
}

/**
 * Unbinds / resets registered device binding
 */
export async function unbindDevice(uid) {
    localStorage.removeItem(LOCAL_BINDING_PREFIX + uid);

    const deletePayload = {
        registeredDeviceId: deleteField(),
        boundDeviceId: deleteField(),
        registeredDeviceModel: deleteField(),
        boundDeviceName: deleteField(),
        deviceBoundAt: deleteField(),
        boundAt: deleteField()
    };

    try {
        await updateDoc(doc(db, "employees", uid), deletePayload);
    } catch (e) {
        console.warn("Unbind employees notice:", e);
    }

    try {
        await updateDoc(doc(db, "users", uid), deletePayload);
    } catch (e) {
        console.warn("Unbind users notice:", e);
    }
}

/**
 * Returns the list of authorized personnel and current seat allocation
 */
export async function getAuthorizedRoster() {
    const policy = await getAccessPolicy();
    const roster = DEFAULT_AUTHORIZED_ROSTER.slice(0, policy.maxAllowedUsers);
    return {
        capacity: policy.maxAllowedUsers,
        totalAuthorized: roster.length,
        roster
    };
}

/**
 * Updates organization user capacity ("certain amount of people")
 */
export async function updateAccessCapacity(newCapacity) {
    const capNum = Math.max(1, parseInt(newCapacity, 10) || DEFAULT_MAX_USERS);
    localStorage.setItem(CAPACITY_STORAGE_KEY, String(capNum));

    try {
        await setDoc(doc(db, "config", "access_policy"), {
            maxAllowedUsers: capNum,
            updatedAt: new Date().toISOString()
        }, { merge: true });
    } catch (e) {
        console.warn("Firestore access policy write notice:", e);
    }

    return capNum;
}

/**
 * 2FA Session state helpers
 */
export function setSession2FA(uid) {
    const currentDeviceId = getOrCreateDeviceId();
    sessionStorage.setItem(SESSION_2FA_PREFIX + uid, JSON.stringify({
        verified: true,
        deviceId: currentDeviceId,
        timestamp: Date.now()
    }));
}

export function isSession2FAVerified(uid) {
    if (!uid) return false;
    try {
        const raw = sessionStorage.getItem(SESSION_2FA_PREFIX + uid);
        if (!raw) return false;
        const data = JSON.parse(raw);
        return data.verified === true && data.deviceId === getOrCreateDeviceId();
    } catch (e) {
        return false;
    }
}

export function clearSession2FA(uid) {
    if (uid) {
        sessionStorage.removeItem(SESSION_2FA_PREFIX + uid);
    }
}
