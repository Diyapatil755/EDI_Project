# Deployed contract

- Address: 0x3030Cd5b3F41972e6102785b0c35C7980F99043B
- Network: Sepolia (chain id 11155111)
- Owner/Relayer wallet: 0x63eE967A01A7042a9fD1eab7f25c280aaAd92DB9

## Known issue
`forge script script/DeployAttendance.s.sol --broadcast` fails on this
machine/RPC combo with a silent revert (status 0, full gas consumed, no
code deployed) even though `forge test` passes and the contract itself
is fine. Cause not fully diagnosed. Workaround that DOES work:

    forge create src/Attendance.sol:Attendance --rpc-url $RPC_URL `
      --private-key $PRIVATE_KEY --broadcast `
      --constructor-args <relayer address>

relay-service/.env's CONTRACT_ADDRESS is already set to the address above
on this machine -- she'll need her own copy of relay-service/.env (not in
git) with the same CONTRACT_ADDRESS, plus her own RPC_URL/RELAYER_PRIVATE_KEY
to run the relay, or just use this machine's running relay over the network.
