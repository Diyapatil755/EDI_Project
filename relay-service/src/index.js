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
 *
 * Day grouping: Attendance.sol now buckets records by IST calendar day
 * on-chain (see Attendance.sol's `dayFor`), not UTC. The relay just passes
 * the client's reported unix timestamp through — it does not need to do
 * any timezone math itself. The once-per-day "AlreadyRecorded" guard is
 * therefore IST-correct even for a check-in/out close to midnight.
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

    // Contract-level limitation, not a bug in this relay: the contract
    // allows exactly one CHECK_IN and one CHECK_OUT per IST day per uid.
    // A second check-in/out the same IST day reverts with this error.
    const status = message.includes('AlreadyRecorded') ? 409 : 500;
    console.error('anchorAttendance failed:', message);
    return res.status(status).json({ error: message });
  }
});

/**
 * GET /tx/:hash
 *
 * Returns real on-chain details for a transaction this relay (or anyone
 * else) submitted to the configured RPC's network — used by the app's
 * "Ledger Anchor Verification" sheet instead of the old hardcoded mock
 * block number / fake merkle root. No auth required: a tx hash is already
 * public once it's on-chain, and the UI only shows it for records the
 * signed-in user can already see in their own history.
 *
 * Returns 404 if the hash isn't found by this RPC node yet (e.g. it was
 * only just submitted and hasn't propagated).
 */
app.get('/tx/:hash', async (req, res) => {
  try {
    const { hash } = req.params;
    if (!/^0x[0-9a-fA-F]{64}$/.test(hash)) {
      return res.status(400).json({ error: 'Not a valid transaction hash' });
    }

    const receipt = await provider.getTransactionReceipt(hash);
    if (!receipt) {
      return res.status(404).json({ error: 'Transaction not found (not yet mined, or wrong network)' });
    }

    const [block, latestBlockNumber, network] = await Promise.all([
      provider.getBlock(receipt.blockNumber),
      provider.getBlockNumber(),
      provider.getNetwork(),
    ]);

    return res.json({
      txHash: receipt.hash,
      blockNumber: receipt.blockNumber,
      timestamp: block ? block.timestamp : null,
      confirmations: Math.max(0, latestBlockNumber - receipt.blockNumber + 1),
      isConfirmed: receipt.status === 1,
      network: network.name === 'sepolia' ? 'Ethereum Sepolia' : network.name,
    });
  } catch (err) {
    const message = err.shortMessage || err.message || 'Unknown error';
    console.error('getTransactionReceipt failed:', message);
    return res.status(500).json({ error: message });
  }
});

app.get('/health', (_req, res) => res.json({ ok: true }));

app.listen(PORT, () => console.log(`Relay listening on :${PORT}`));
