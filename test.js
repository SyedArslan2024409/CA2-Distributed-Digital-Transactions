const solc = require('solc');
const fs = require('fs');
const ganache = require('ganache');
const { ethers } = require('ethers');
process.removeAllListeners('unhandledRejection'); process.on('unhandledRejection', () => {});

const src = fs.readFileSync(__dirname + '/UrbanMoveTaxiBooking.sol', 'utf8');
const out = JSON.parse(solc.compile(JSON.stringify({
  language: 'Solidity',
  sources: { 'U.sol': { content: src } },
  settings: { optimizer: { enabled: true, runs: 200 }, outputSelection: { '*': { '*': ['abi', 'evm.bytecode'] } } }
})));
if (out.errors) out.errors.forEach(e => console.log(e.severity, e.formattedMessage));
if (out.errors && out.errors.some(e => e.severity === 'error')) process.exit(1);
const c = out.contracts['U.sol'].UrbanMoveTaxiBooking;

(async () => {
  const provider = new ethers.BrowserProvider(ganache.provider({ logging: { quiet: true }, chain: { hardfork: 'shanghai' } }), undefined, { cacheTimeout: -1 });
  const [op, pass, drv, drv2, stranger] = await Promise.all([0,1,2,3,4].map(i => provider.getSigner(i)));
  const f = new ethers.ContractFactory(c.abi, c.evm.bytecode.object, op);
  const k = await f.deploy(60); await k.waitForDeployment();
  const A = async (n, p) => { try { const t = await p; await t.wait(); console.log('PASS', n); } catch (e) { console.log('FAIL', n, e.message.slice(0,100)); } };
  const R = async (n, p, msg) => { try { const t = await p; await t.wait(); console.log('FAIL (should revert)', n); } catch (e) { const r = (e.info && e.info.error && e.info.error.data && e.info.error.data.reason) || e.reason || e.shortMessage || e.message; console.log(r.includes(msg) ? 'PASS revert' : 'CHECK', n, '->', r); } };
  const ev = async (tx) => { const r = await (await tx).wait(); return r.logs.map(l => { try { return k.interface.parseLog(l); } catch { return null; } }).filter(Boolean).map(p => p.name + '(' + p.args.map(a => a.toString()).join(', ') + ')'); };
  const pa = await pass.getAddress(), da = await drv.getAddress(), d2 = await drv2.getAddress();
  const eth = ethers.parseEther;
  const h1 = await k.hashLocation('12 Grafton St, Dublin 2'), h2 = await k.hashLocation('Dublin Airport T1');

  await R('unverified driver', k.connect(pass).createBooking(da, h1, h2, { value: eth('1') }), 'not verified');
  console.log(await ev(k.verifyDriver(da)));
  console.log('verified?', await k.verifiedDrivers(da), 'block', await provider.getBlockNumber());
  await R('non-owner verify', k.connect(stranger).verifyDriver(d2), 'Only UrbanMove');
  // Happy path
  console.log(await ev(k.connect(pass).createBooking(da, h1, h2, { value: eth('1') })));
  await R('stranger accept', k.connect(stranger).acceptBooking(1), 'assigned driver');
  console.log(await ev(k.connect(drv).acceptBooking(1)));
  await R('complete before start', k.connect(drv).completeJourney(1), 'not in progress');
  console.log(await ev(k.connect(drv).startJourney(1)));
  console.log(await ev(k.connect(drv).completeJourney(1)));
  await R('driver claim early', k.connect(drv).claimPayment(1), 'window');
  const before = await provider.getBalance(da);
  console.log(await ev(k.connect(pass).confirmAndPay(1)));
  console.log('driver gained', ethers.formatEther((await provider.getBalance(da)) - before), 'platformBalance', ethers.formatEther(await k.platformBalance()));
  await R('double pay', k.connect(pass).confirmAndPay(1), 'not completed');
  // Cancel before accept
  await k.connect(pass).createBooking(da, h1, h2, { value: eth('1') });
  console.log(await ev(k.connect(pass).cancelBooking(2)));
  // Cancel after accept (fee)
  await k.connect(pass).createBooking(da, h1, h2, { value: eth('1') });
  await k.connect(drv).acceptBooking(3);
  console.log(await ev(k.connect(pass).cancelBooking(3)));
  // Driver cancel
  await k.connect(pass).createBooking(da, h1, h2, { value: eth('1') });
  await k.connect(drv).acceptBooking(4);
  console.log(await ev(k.connect(drv).driverCancel(4)));
  // Dispute
  await k.connect(pass).createBooking(da, h1, h2, { value: eth('1') });
  await k.connect(drv).acceptBooking(5); await k.connect(drv).startJourney(5); await k.connect(drv).completeJourney(5);
  console.log(await ev(k.connect(pass).raiseDispute(5)));
  await R('non-owner resolve', k.connect(pass).resolveDispute(5, 50), 'Only UrbanMove');
  console.log(await ev(k.resolveDispute(5, 50)));
  // Auto-claim after window
  await k.connect(pass).createBooking(da, h1, h2, { value: eth('1') });
  await k.connect(drv).acceptBooking(6); await k.connect(drv).startJourney(6); await k.connect(drv).completeJourney(6);
  await provider.send('evm_increaseTime', [61]); await provider.send('evm_mine', []);
  await R('dispute after window', k.connect(pass).raiseDispute(6), 'closed');
  console.log(await ev(k.connect(drv).claimPayment(6)));
  console.log(await ev(k.withdrawCommission()));
  console.log('contract balance', ethers.formatEther(await k.contractBalance()));
})().catch(e => { console.log('ERR', (e.info && e.info.error && e.info.error.message) || e.message); });
