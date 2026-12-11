import fs from 'node:fs';
import { Cl, cvToString, deserializeCV } from '@stacks/transactions';
import { SimulationBuilder, getSimulationResult, submitSimulationSteps, callContract } from 'stxer';

const NODE = process.env.STACKS_API_URL || 'https://api.hiro.so';
const OUT = process.env.SIM_RESULTS_DIR || 'simulations/results/mia-rung';
const DAO = 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH';
const BASE = `${DAO}.base-dao`, DIRECT = `${DAO}.ccd001-direct-execute`;
const MIA = 'SP1H1733V5MZ3SZ9XRW9FKYGEZT0JDGEB8Y634C7R.miamicoin-token-v2';
const APPROVERS = ['SP7DGES13508FHRWS1FB0J3SZA326FP6QRMB6JDE', 'SP3YYGCGX1B62CYAH4QX7PQE63YXG7RDTXD8BQHJQ',
  'SPN4Y5QPGQA8882ZXW90ADC2DHYXMSTN8VAR8C3X', 'SP2R0DQYR7XHD161SH2GK49QRP1YSV7HE9JSG7W6G', 'SP372JVX6EWE2M0XPA84MWZYRRG2M6CAC4VVC12V1'];
const A = 'SP3HXJJMJQ06GNAZ8XWDN1QM48JEDC6PP6W3YZPZJ', B = 'SP22WH53NS94VR6N145ZX77BK4S0EWFBE41VW3Z6B', C = 'SP1FJ0MY8M18KZF43E85WJN48SDXYS1EC4BCQW02S';
const FUNDER = process.env.STX_FUNDER || 'SP2XXSW2KPPTY7KJDYS9RQ868D7JH58QSZKK8KXAV';
const D = 'SP102V8P0F7JX67ARQ77WEA3D3CFB5XW39REDT0AM';
const BOOK = `${D}.ccd015-redemption-book-mia-stx`, VAULT = `${D}.ccd016-swap-vault-mia-v2`;
const PROPOSAL = `${D}.ccip028-activate-mia-fair-redemption`;
const BPS = [250, 500, 750, 1000, 1500, 2000, 2500, 3000, 3500, 3750];
const R = Object.fromEntries(BPS.map(function r(b) { return [b, `${D}.mia-rung-${b}-v1`]; }));
const FAKE = `${D}.mia-rung-fake-v1`, DISPATCH = `${D}.mia-rung-dispatch`, SEND = `${D}.sim-stx-send`;
const M = 1000000n, PS = 100000000n;

fs.mkdirSync(OUT, { recursive: true });
const report = { status: 'running', checks: [] };
let sid;
function save() { fs.writeFileSync(`${OUT}/result.json`, JSON.stringify(report, null, 2) + '\n'); }
function check(label, actual, expected) {
  const pass = typeof expected === 'function' ? expected(actual) : String(actual) === String(expected);
  report.checks.push({ label, actual: String(actual), pass }); save();
  console.log(`${pass ? 'PASS' : 'FAIL'} ${label}: ${actual}`);
  if (!pass) throw new Error(`${label}: ${actual}`);
  return actual;
}
function ok(v) { return v.startsWith('(ok'); }
function uint(v) { const m = String(v).match(/u(\d+)/); if (!m) throw new Error(`not uint: ${v}`); return BigInt(m[1]); }
function field(v, k) { const m = String(v).match(new RegExp(`\\(${k} u(\\d+)`)); return m ? BigInt(m[1]) : null; }
function p(c) { return Cl.principal(c); }
function rungs(list) { return Cl.list(list.map(p)); }
function alloc(pairs) { return Cl.list(pairs.map(function a([r, amt]) { return Cl.tuple({ rung: p(r), amount: Cl.uint(amt) }); })); }
function src(path) { return fs.readFileSync(path, 'utf8'); }
async function read(contract, code) {
  const r = await submitSimulationSteps(sid, { steps: [{ Eval: [D, '', contract, code] }] });
  const s = r.steps[0].Result ?? r.steps[0];
  if (s?.Eval && 'Ok' in s.Eval) return cvToString(deserializeCV(s.Eval.Ok));
  throw new Error(JSON.stringify(s));
}
async function call(label, sender, contract, fn, args = [], expected = ok) {
  const r = await callContract(sid, { sender, contract, functionName: fn, functionArgs: args, fee: 0 });
  return check(label, r.vmError || (r.pcAborted ? 'pc-aborted' : r.result), expected);
}
async function advance(n) {
  const r = await submitSimulationSteps(sid, { steps: [{ AdvanceBlocks: { bitcoin_blocks: n, stacks_blocks_per_bitcoin: 1 } }] });
  const s = r.steps[0].Result ?? r.steps[0];
  if (!s?.AdvanceBlocks?.Ok) throw new Error(JSON.stringify(s).slice(0, 500));
}
async function mia(who) { return uint(await read(MIA, `(get-balance '${who})`)); }
async function stx(who) { return uint(await read(BOOK, `(stx-get-balance '${who})`)); }
async function offer(who) { return read(BOOK, `(get-offer '${who})`); }
function ask(amount, par, bps) { return (amount * par / PS) * (10000n - BigInt(bps)) / 10000n; }

async function main() {
  const tip = (await (await fetch(`${NODE}/extended/v1/block?limit=1`)).json()).results[0];
  const rung = src('contracts/rungs/mia-rung.clar');
  let b = SimulationBuilder.new({ stacksNodeAPI: NODE }).useBlockHeight(tip.height).withSender(D);
  b = b.addContractDeploy({ contract_name: 'ccd015-redemption-book-mia-stx', source_code: src('contracts/extensions/ccd015-redemption-book-mia-stx.clar') });
  b = b.addContractDeploy({ contract_name: 'ccd016-swap-vault-mia-v2', source_code: src('contracts/extensions/ccd016-swap-vault-mia-v2.clar') });
  for (const bps of BPS) b = b.addContractDeploy({ contract_name: `mia-rung-${bps}-v1`, source_code: rung });
  b = b.addContractDeploy({ contract_name: 'mia-rung-fake-v1', source_code: rung });
  b = b.addContractDeploy({ contract_name: 'mia-rung-dispatch', source_code: src('contracts/rungs/mia-rung-dispatch.clar') });
  b = b.addContractDeploy({ contract_name: 'ccip028-activate-mia-fair-redemption', source_code: src('contracts/proposals/ccip028-activate-mia-fair-redemption.clar') });
  b = b.addContractDeploy({ contract_name: 'sim-stx-send', source_code: '(define-public (send (amount uint) (to principal)) (stx-transfer? amount tx-sender to))\n' });
  sid = await b.run();
  report.url = `https://stxer.xyz/simulations/mainnet/${sid}`; report.parentHeight = tip.height; console.log(report.url); save();
  const res = await getSimulationResult(sid);
  for (const [i, s] of res.steps.entries()) {
    const t = s.Result?.Transaction?.Ok;
    check(`deploy #${i}`, t && !t.vm_error ? cvToString(deserializeCV(t.result)) : JSON.stringify(s.Result).slice(0, 400), function d(v) { return v === 'true' || v === '(ok true)'; });
  }

  for (const bps of BPS) await call(`init ${bps}`, C, R[bps], 'initialize', [Cl.uint(bps)]);
  await call('init twice -> u7002', C, R[250], 'initialize', [Cl.uint(250)], '(err u7002)');
  await call('wrong bps for name -> u7009', C, FAKE, 'initialize', [Cl.uint(250)], '(err u7009)');
  check('book seats the 10 rungs', (await Promise.all(BPS.map(function r(x) { return read(BOOK, `(is-rung '${R[x]})`); }))).join(), Array(10).fill('true').join());
  check('a clone is not seated', await read(BOOK, `(is-rung '${FAKE})`), 'false');

  const a0 = await mia(A), b0 = await mia(B);
  await call('A dispatches 4M: 2M@2.5% 1M@5% 1M@15%', A, DISPATCH, 'deposit', [Cl.uint(4000000n * M), alloc([[R[250], 2000000n * M], [R[500], 1000000n * M], [R[1500], 1000000n * M]])], '(ok u4000000000000)');
  await call('B deposits 3M@2.5%', B, R[250], 'deposit', [Cl.uint(3000000n * M)]);
  check('A spent 4M', a0 - (await mia(A)), 4000000n * M);
  check('MIA waits in the 2.5% rung before par', await mia(R[250]), 5000000n * M);
  await call('push before par places nothing', C, DISPATCH, 'push', [rungs([R[250], R[500], R[1500]])], '(ok u0)');
  await call('clone rung -> u29104', C, DISPATCH, 'push', [rungs([FAKE])], '(err u29104)');
  await call('same rung twice -> u29105', C, DISPATCH, 'push', [rungs([R[250], R[250]])], '(err u29105)');
  await call('over 10M in one rung -> u7017', C, R[250], 'deposit', [Cl.uint(5000001n * M)], '(err u7017)');

  // donation over the 10M cap before activation (bounty mxi2firs F1): the
  // proposal's push must still seat the rung at the book max
  await call('B fills the 37.5% rung to the 10M cap', B, R[3750], 'deposit', [Cl.uint(10000000n * M)]);
  await call('C sends 1 uMIA straight to the full rung', C, MIA, 'transfer', [Cl.uint(1n), p(C), p(R[3750]), Cl.none()]);
  for (const who of APPROVERS) {
    if ((await read(BASE, `(executed-at '${PROPOSAL})`)) !== 'none') break;
    await call(`signal ${who}`, who, DIRECT, 'direct-execute', [p(PROPOSAL)]);
  }
  check('CCIP-028 executed', await read(BASE, `(executed-at '${PROPOSAL})`), function s(v) { return v.startsWith('(some'); });
  check('vault is an extension', await read(BASE, `(is-extension '${VAULT})`), 'true');
  const par = uint(await read(BOOK, '(get-par-scaled)'));
  check('par set', par > 0n, true);
  const o250 = await offer(R[250]), o500 = await offer(R[500]), o1500 = await offer(R[1500]);
  check('2.5% rung placed 5M at 97.5% par', `${field(o250, 'amount')}/${field(o250, 'ustx')}`, `${5000000n * M}/${ask(5000000n * M, par, 250)}`);
  check('5% rung placed 1M at 95% par', field(o500, 'ustx'), ask(1000000n * M, par, 500));
  check('15% rung placed 1M at 85% par', field(o1500, 'ustx'), ask(1000000n * M, par, 1500));
  check('empty rung not placed', await offer(R[750]), 'none');
  check('full rung + 1 uMIA donation still placed at the 10M max', field(await offer(R[3750]), 'amount'), 10000000n * M);
  check('the 1 uMIA waits in the rung', await mia(R[3750]), 1n);
  await call('B withdraws all from the 37.5% rung', B, R[3750], 'withdraw', [Cl.uint(10000000n * M)], function w(v) { return v.includes(`(mia u${10000000n * M + 1n})`); });
  check('37.5% offer gone', await offer(R[3750]), 'none');
  check('2.5% rung holds nothing outside the book', await mia(R[250]), 0n);
  await call('push on a seated rung with nothing resting reprices in place', C, R[250], 'push', [], '(ok false)');
  check('seated offer unchanged at the same par', `${field(await offer(R[250]), 'amount')}/${field(await offer(R[250]), 'ustx')}`, `${field(o250, 'amount')}/${field(o250, 'ustx')}`);

  await call('regular offer of 50k -> u15005', C, BOOK, 'place-offer', [Cl.uint(50000n * M), Cl.uint(50000n * M * par / PS)], '(err u15005)');
  await call('bundler offers 1M at par', C, BOOK, 'place-offer', [Cl.uint(1000000n * M), Cl.uint(1000000n * M * par / PS)]);
  const ask250 = field(o250, 'ustx'), ask500 = field(o500, 'ustx'), ask1500 = field(o1500, 'ustx');
  const budget = ask1500 + ask500 + ask250 / 2n;
  await call('STX lands in the book', FUNDER, SEND, 'send', [Cl.uint(budget), p(BOOK)]);
  await call('cross before one week -> u15014', C, BOOK, 'cross-book', [], '(err u15014)');
  await advance(1008);
  const c1 = await mia(C);
  await call('cross after one week', C, BOOK, 'cross-book');
  await call('1 STX more lands in the book', FUNDER, SEND, 'send', [Cl.uint(M), p(BOOK)]);
  await call('second cross at once -> u15013', C, BOOK, 'cross-book', [], '(err u15013)');
  check('bundler at par got nothing', await mia(C), c1);
  check('15% rung filled', await offer(R[1500]), 'none');
  check('5% rung filled', await offer(R[500]), 'none');
  const left = field(await offer(R[250]), 'amount');
  check('2.5% rung half filled', left > 2400000n * M && left < 2600000n * M, true);

  const half = budget - ask1500 - ask500;
  const aS0 = await stx(A);
  await call('A claims across 3 rungs', A, DISPATCH, 'claim', [rungs([R[250], R[500], R[1500]])]);
  check('A STX = 15% + 5% fills + 2/5 of the 2.5% fill', (await stx(A)) - aS0, function n(d) { const e = ask1500 + ask500 + half * 2n / 5n; return d <= e && d >= e - 5n; });

  await call('C joins the half-filled 2.5% rung with 1M', C, R[250], 'deposit', [Cl.uint(1000000n * M)]);
  check('2.5% offer grew by 1M and repriced', `${field(await offer(R[250]), 'amount')}/${field(await offer(R[250]), 'ustx')}`, `${left + 1000000n * M}/${ask(left + 1000000n * M, par, 250)}`);
  const cM0 = await mia(C), cS0 = await stx(C);
  await call('C withdraws everything', C, DISPATCH, 'withdraw', [alloc([[R[250], 2000000n * M]])]);
  check('C gets back its 1M, not a share of old fills', (await mia(C)) - cM0, function n(d) { return d <= 1000000n * M && d >= 1000000n * M - 2n; });
  check('C got no STX from fills before it joined', (await stx(C)) - cS0, 0n);
  check('withdraw put the rest straight back in the book', field(await offer(R[250]), 'amount'), left);

  const aM0 = await mia(A);
  await call('sold-out rung: A has no position left -> u7006', A, R[500], 'withdraw', [Cl.uint(M)], '(err u7006)');
  await call('A withdraws all from the 2.5% rung', A, DISPATCH, 'withdraw', [alloc([[R[250], 10000000n * M]])]);
  check('A got about 2/5 of the unfilled 2.5% MIA', (await mia(A)) - aM0, function n(d) { const e = left * 2n / 5n; return d <= e + 2n && d >= e - 2n; });
  await call('B withdraws all', B, DISPATCH, 'withdraw', [alloc([[R[250], 10000000n * M]])]);
  for (const r of [R[250], R[500], R[1500]]) {
    const n = r.split('.')[1];
    check(`${n} MIA dust <= 2`, await mia(r), function z(v) { return v <= 2n; });
    check(`${n} offer gone`, await offer(r), 'none');
  }
  check('A+B MIA = start - burned + 1 uMIA donation', (await mia(A)) + (await mia(B)), function n(v) { const e = a0 + b0 + 1n - (7000000n * M - left); return v <= e && v >= e - 5n; });
  // partial fill leaving under 10k MIA: the rest is refunded, not kept as dust
  const parAsk = 1000000n * M * par / PS;
  const fuel = parAsk - parAsk * 5000n / 1000000n; // leaves ~5k MIA unbought
  await call('fuel that leaves ~5k MIA of the bundler offer', FUNDER, SEND, 'send', [Cl.uint(fuel), p(BOOK)]);
  await advance(2);
  const cM1 = await mia(C);
  const crossed = await call('cross partially fills the bundler offer', C, BOOK, 'cross-book');
  const bought = field(crossed, 'acquired');
  check('leftover under 10k is not kept in the book', await offer(C), 'none');
  check('C got exactly the unbought MIA back (< 10k)', (await mia(C)) - cM1, function n(d) { return d === 1000000n * M - bought && d < 10000n * M; });
  report.status = 'passed'; save();
  console.log(`PASS ${report.checks.length}/${report.checks.length} ${report.url}`);
}
main().catch(function fail(e) { report.status = 'failed'; report.error = String(e.stack || e); save(); console.error(e); process.exitCode = 1; });
