require('dotenv').config();
const express = require('express');
const { ethers } = require('ethers');
const admin = require('firebase-admin');
const contractAbi = require('./contractAbi.json');

const {
  PORT = 3000,
  RPC_URL,
  RELAYER_PRIVATE_KEY,
  CONTRACT_ADDRESS,
  FIREBASE_SERVICE_ACCOUNT_JSON,
} = process.env;

for (const [key, val] of Object.entries({
  RPC_URL,
  RELAYER_PRIVATE_KEY,
  CONTRACT_ADDRESS,
  FIREBASE_SERVICE_ACCOUNT_JSON,
})) {
  if (!val) {
    console.error(`Missing required env var: ${key}. Check .env against .env.example.`);
    process.exit(1);
  }
}

admin.initializeApp({
  credential: admin.credential.cert(require(require('path').resolve(FIREBASE_SERVICE_ACCOUNT_JSON))),
});

const provider = new ethers.JsonRpcProvider(RPC_URL);
const wallet = new ethers.Wallet(RELAYER_PRIVATE_KEY, provider);
const contract = new ethers.Contract(CONTRACT_ADDRESS, contractAbi, wallet);

// Must match the Solidity enum Attendance.AttendanceType order exactly.
const AttendanceType = { CHECK_IN: 0, CHECK_OUT: 1 };

const app = express();
app.use(express.json());

/**
 * POST /anchor
 * Headers: Authorization: Bearer <firebase-id-token>
 * Body:    { "type": "CHECK_IN" | "CHECK_OUT", "timestamp": <unix-seconds, optional> }
 *
 * The server verifies the Firebase ID token itself and takes uid from the
 * decoded token — it never trusts a client-supplied uid. This relay only
 * submits the already-client-approved anchor transaction; it does not
 * re-validate geofence/liveness/mock-location evidence. That validation
 * still happens client-side in attendance_repository.dart and is a known,
 * explicitly out-of-scope weak point for this piece of work.
 */
app.post('/anchor', async (req, res) => {
  try {
    const authHeader = req.headers.authorization || '';
    const idToken = authHeader.startsWith('Bearer ') ? authHeader.slice(7) : null;
    if (!idToken) {
      return res.status(401).json({ error: 'Missing bearer token' });
    }

    const decoded = await admin.auth().verifyIdToken(idToken);
    const uid = decoded.uid;

    const { type, timestamp } = req.body || {};
    if (type !== 'CHECK_IN' && type !== 'CHECK_OUT') {
      return res.status(400).json({ error: "type must be 'CHECK_IN' or 'CHECK_OUT'" });
    }

    const clientTimestamp = Number.isFinite(timestamp)
      ? Math.floor(timestamp)
      : Math.floor(Date.now() / 1000);

    const uidHash = ethers.keccak256(ethers.toUtf8Bytes(uid));
    const attendanceType = AttendanceType[type];

    const tx = await contract.anchorAttendance(uidHash, attendanceType, clientTimestamp);
    const receipt = await tx.wait();

    return res.json({
      txHash: receipt.hash,
      blockNumber: receipt.blockNumber,
    });
  } catch (err) {
    // ethers v6 surfaces a decoded custom-error name in shortMessage/reason
    // when the ABI's error fragments are present, which they are here.
    const message = err.shortMessage || err.reason || err.message || 'Unknown error';

    // Known contract-level limitation, not a bug in this relay: the
    // contract allows exactly one CHECK_IN and one CHECK_OUT per UTC day
    // per uid. A second check-in/out the same day reverts with this error.
    // Because block.timestamp uses UTC days (not IST), a check-out shortly
    // after midnight IST can land on a different on-chain "day" than the
    // matching check-in. This is a contract-level decision, not something
    // this relay silently works around — flag to the team before relying
    // on same-day pairing across a midnight-IST boundary.
    const status = message.includes('AlreadyRecorded') ? 409 : 500;
    console.error('anchorAttendance failed:', message);
    return res.status(status).json({ error: message });
  }
});

app.get('/health', (_req, res) => res.json({ ok: true }));

app.listen(PORT, () => console.log(`Relay listening on :${PORT}`));
