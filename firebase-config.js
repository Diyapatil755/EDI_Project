// Firebase Configuration for VIT Pune Smart Attendance Portal
// Attendance Project: attendance-demo-1317e

import { initializeApp } from "https://www.gstatic.com/firebasejs/12.2.1/firebase-app.js";
import {
    getAuth,
    signInWithEmailAndPassword,
    signOut,
    onAuthStateChanged,
    RecaptchaVerifier,
    PhoneAuthProvider,
    linkWithCredential
} from "https://www.gstatic.com/firebasejs/12.2.1/firebase-auth.js";
import {
    getFirestore,
    doc,
    getDoc,
    setDoc,
    updateDoc,
    deleteField,
    onSnapshot,
    collection,
    getDocs,
    query,
    where
} from "https://www.gstatic.com/firebasejs/12.2.1/firebase-firestore.js";

export const firebaseConfig = {
    apiKey: "AIzaSyB3ugtSjVcwUAaXjsf53GE95cop5qN0H-Y",
    authDomain: "attendance-demo-1317e.firebaseapp.com",
    projectId: "attendance-demo-1317e",
    storageBucket: "attendance-demo-1317e.firebasestorage.app",
    messagingSenderId: "576338515275",
    appId: "1:576338515275:web:3d7c059e9364bd01f2c4ce",
    measurementId: "G-HQ20B4YRKJ"
};

export const app = initializeApp(firebaseConfig);
export const auth = getAuth(app);
export const db = getFirestore(app);

export {
    signInWithEmailAndPassword,
    signOut,
    onAuthStateChanged,
    RecaptchaVerifier,
    PhoneAuthProvider,
    linkWithCredential,
    doc,
    getDoc,
    setDoc,
    updateDoc,
    deleteField,
    onSnapshot,
    collection,
    getDocs,
    query,
    where
};
