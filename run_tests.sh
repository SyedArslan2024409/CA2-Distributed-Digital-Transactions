#!/bin/bash
# Compiles UrbanMoveTaxiBooking.sol and runs every booking, payment, cancel and dispute scenario
# on a local Ganache chain. Needs Node.js 18+ installed.
cd "$(dirname "$0")"
[ -d node_modules ] || npm install --no-audit --no-fund solc@0.8.26 ganache ethers@6
node test.js 2>&1 | grep -v -i -E "uws|Require stack|^- |Falling back|^$"
