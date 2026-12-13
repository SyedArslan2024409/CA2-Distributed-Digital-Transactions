# UrbanMove Taxi Services: Blockchain Booking and Payment Prototype

Student: Syed (2024409), CCT College Dublin
Assessment: Blockchain consultancy task for UrbanMove Taxi Services (Robust Blockchain Solutions)

## What this project is

A prototype Solidity smart contract that automates taxi booking and fare payment between a passenger and a driver. The fare is held in escrow when the passenger books and is released to the driver when the journey is confirmed.

Personal data is not stored on-chain. Pickup and drop-off addresses are stored only as hashes, to support GDPR data minimisation and erasure.

## Files

| File | Purpose |
|------|---------|
| `UrbanMoveTaxiBooking.sol` | The smart contract (Solidity 0.8.20 or higher) |
| `run_tests.sh` | Shell script that compiles the contract and runs all test scenarios on a local Ganache chain |
| `test.js` | Test code used by `run_tests.sh` (keep in the same folder) |
| `test_output.txt` | Saved output from a test run |
| Report (Word) | Answers to Questions 1 to 3 (700 words or fewer) |
| Poster (PowerPoint) | One-page A3 poster |
| Supporting document (Word) | Remix test plan and diagram guide |

## Tools used

Solidity, Remix IDE, Ganache, MetaMask, Node.js (for the test script), Shell script.

## How the contract works

Roles: the **operator** (UrbanMove, who deploys the contract), **drivers** (verified by the operator) and **passengers**.

Booking states:

`Booked -> Accepted -> InProgress -> Completed -> Paid`

Side paths: `Cancelled`, and `Disputed -> Resolved`.

| Function | Who can call it | What it does |
|----------|-----------------|--------------|
| `verifyDriver` / `revokeDriver` | Operator | Marks a driver as licence-checked, or removes the mark |
| `createBooking` | Passenger | Sends the fare into escrow. Fails if the driver is not verified |
| `acceptBooking`, `startJourney`, `completeJourney` | Booked driver | Moves the journey forward in order |
| `confirmAndPay` | Passenger | Releases the fare: 90% to the driver, 10% commission to the operator |
| `claimPayment` | Driver | Claims payment if the passenger does not respond within the confirmation window |
| `cancelBooking` | Passenger | Free before acceptance. 20% fee to the driver after acceptance |
| `driverCancel` | Driver | Full refund to the passenger |
| `raiseDispute` | Passenger | Opens a dispute inside the confirmation window |
| `resolveDispute` | Operator | Splits the escrow by a percentage |
| `withdrawCommission` | Operator | Withdraws earned commission |
| `hashLocation` | Anyone | Helper that hashes an address string for testing |

## Run in Remix with Ganache and MetaMask

1. Open https://remix.ethereum.org and create a new file `UrbanMoveTaxiBooking.sol`. Paste in the code.
2. In the **Solidity compiler** tab, choose version 0.8.20 or higher and click **Compile**.
3. Start Ganache and connect MetaMask to it (RPC `http://127.0.0.1:7545`, or `8545` for the CLI). Import a Ganache private key into MetaMask if using it.
4. In the **Deploy** tab, choose the environment:
   - **Dev - Ganache Provider** (RPC URL as above), or
   - **Injected Provider - MetaMask**.
5. Enter `60` next to the **Deploy** button (the confirmation window in seconds) and click **Deploy**. Account 0 becomes the operator.
6. Test the functions. For payable calls, enter the amount in the **Value** box and select **Ether**. Switch caller with the **Account** dropdown.

Suggested accounts: Account 0 is the operator, Account 1 the passenger, Account 2 the driver, Account 3 a stranger.

Events appear under `logs` in the Remix terminal. Failed calls show a revert message.

## Run the automated tests

Needs Node.js 18 or higher and internet access for the first run.

```bash
chmod +x run_tests.sh
./run_tests.sh
```

The script installs the compiler, Ganache and ethers on first use, compiles the contract, and runs every scenario: booking, payment, cancellations, dispute, auto-claim after the time window, commission withdrawal and invalid calls that should be rejected. Lines starting with `PASS` are checks that worked as expected. The saved result is in `test_output.txt`.

## Limitations

- Uses ETH as the payment currency. A real system would need a euro-pegged token or a price oracle.
- The operator is the only arbiter in disputes.
- It has not been security audited and is for study purposes only.
