# Attendance.sol — Foundry project

Replaces the old, stale `admin` branch `blockchain/attendance.sol` — that
file's interface (`addEmployee`/`markAttendance`) did not match what the
relay actually calls (`anchorAttendance`/`relayer`). This is the real
source for the contract the relay and the Flutter app now target.

Verified locally before shipping: `forge build` compiles clean and
`forge test` passes all 10 tests, including a test that specifically
reproduces and fixes the UTC/IST day-boundary bug the relay's code
previously just left as a documented limitation (see `test/Attendance.t.sol`
-> `test_ISTDayGroupingAcrossUTCMidnight`).

## What changed vs. the stale version

- Matches the relay's real ABI: `owner`, `relayer`, `setRelayer`,
  `anchorAttendance(bytes32 uidHash, uint8 type, uint256 timestamp)`.
- Only the `relayer` address can write (`onlyRelayer`), not "any employee
  with a wallet" — employees never hold a wallet or pay gas in this design,
  the backend relays for them.
- Attendance "days" are bucketed in IST (UTC+5:30), not UTC, so a
  check-in/out close to the UTC day rollover (05:30 AM IST) doesn't get
  mis-grouped. This removes the need for any timezone workaround in the
  relay or the app.
- Hashes the uid with keccak256 before it ever reaches the chain (the relay
  already did this — the contract now explicitly documents and expects it).

## One-time setup

```bash
curl -L https://foundry.paradigm.xyz | bash   # installs foundryup
foundryup                                     # installs forge/cast/anvil

cd blockchain
forge install foundry-rs/forge-std
cp .env.example .env
# edit .env: PRIVATE_KEY (a wallet funded with a little Sepolia ETH),
# RPC_URL (Infura/Alchemy Sepolia endpoint), ETHERSCAN_API_KEY (optional).
```

Get Sepolia ETH from a faucet, e.g. https://sepoliafaucet.com or
https://www.alchemy.com/faucets/ethereum-sepolia (a few cents' worth is
enough for dozens of attendance anchors).

## Build & test

```bash
forge build
forge test -vv
```

You should see `10 passed; 0 failed`.

## Deploy to Sepolia

```bash
source .env
forge script script/DeployAttendance.s.sol \
  --rpc-url "$RPC_URL" \
  --broadcast \
  --verify           # drop this flag if you didn't set ETHERSCAN_API_KEY
```

Copy the `Attendance deployed at: 0x...` address from the output.

## Wire it to the relay

1. Open `relay-service/.env` and set `CONTRACT_ADDRESS` to the address you
   just deployed. **The old address in that file belonged to this stale
   contract's predecessor and will not work with the new ABI.**
2. `relay-service/src/contractAbi.json` in this deliverable is the exact
   ABI `forge build` produced for this contract — already copied over, you
   don't need to regenerate it unless you change `Attendance.sol`.
3. `cd relay-service && npm install && npm start`. `GET /health` should
   return `{"ok":true}`.

## Wire it to the Flutter app

See `flutter-changes/AUTH_SETUP.md` — in short, once the relay is running,
flip `AppConstants.useMockLedger` to `false` and set
`AppConstants.relayBaseUrl` to wherever the relay is reachable from the
app.
