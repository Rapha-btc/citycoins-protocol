import fs from 'node:fs';
import { Cl, cvToString, deserializeCV } from '@stacks/transactions';
import { SimulationBuilder, getSimulationResult, submitSimulationSteps, callContract } from 'stxer';
import { DISCOUNTS, rungName, rungSource, codeHash } from '../scripts/gen-mia-rungs.mjs';

const NODE = process.env.STACKS_API_URL || 'https://api.hiro.so';
const OUT = process.env.SIM_RESULTS_DIR || 'simulations/results/mia-rung';
const D = 'SP287ZSWRHF9NJEM0RE4SC5E9X6MVQCA8DTTQCC1P';
const DAO = 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH';
const BASE = `${DAO}.base-dao`, DIRECT = `${DAO}.ccd001-direct-execute`;
const BOOK = `${D}.ccd015-redemption-book-mia-stx`, PROPOSAL = `${D}.ccip028-activate-mia-fair-redemption`;
const MIA = 'SP1H1733V5MZ3SZ9XRW9FKYGEZT0JDGEB8Y634C7R.miamicoin-token-v2';
const APPROVERS = ['SP7DGES13508FHRWS1FB0J3SZA326FP6QRMB6JDE', 'SP3YYGCGX1B62CYAH4QX7PQE63YXG7RDTXD8BQHJQ',
  'SPN4Y5QPGQA8882ZXW90ADC2DHYXMSTN8VAR8C3X', 'SP2R0DQYR7XHD161SH2GK49QRP1YSV7HE9JSG7W6G', 'SP372JVX6EWE2M0XPA84MWZYRRG2M6CAC4VVC12V1'];
const A = 'SP3HXJJMJQ06GNAZ8XWDN1QM48JEDC6PP6W3YZPZJ', B = 'SP22WH53NS94VR6N145ZX77BK4S0EWFBE41VW3Z6B', C = 'SP1FJ0MY8M18KZF43E85WJN48SDXYS1EC4BCQW02S';
const FUNDER = process.env.STX_FUNDER || 'SP2XXSW2KPPTY7KJDYS9RQ868D7JH58QSZKK8KXAV';
const DEPLOYER = 'SP102V8P0F7JX67ARQ77WEA3D3CFB5XW39REDT0AM';
const R = Object.fromEntries(DISCOUNTS.map(function r(b) { return [b, `${DEPLOYER}.${rungName(b)}`]; }));
const DUP = `${DEPLOYER}.mia-rung-0250-b`, FAKE = `${DEPLOYER}.mia-rung-fake`;
const DISPATCH = `${DEPLOYER}.mia-rung-dispatch`, VOTE = `${DEPLOYER}.mia-rung-vote`, SEND = `${DEPLOYER}.sim-stx-send`;
const ALL = [...DISCOUNTS.slice(0, 9).map(function r(b) { return R[b]; }), DUP];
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
async function read(contract, code) {
  const r = await submitSimulationSteps(sid, { steps: [{ Eval: [DEPLOYER, '', contract, code] }] });
  const s = r.steps[0].Result ?? r.steps[0];
  if (s?.Eval && 'Ok' in s.Eval) return cvToString(deserializeCV(s.Eval.Ok));
  throw new Error(JSON.stringify(s));
}
async function call(label, sender, contract, fn, args = [], expected = ok) {
  const r = await callContract(sid, { sender, contract, functionName: fn, functionArgs: args, fee: 0 });
  return check(label, r.vmError || (r.pcAborted ? 'pc-aborted' : r.result), expected);
}
async function mia(who) { return uint(await read(MIA, `(get-balance '${who})`)); }
async function stx(who) { return uint(await read(BOOK, `(stx-get-balance '${who})`)); }
async function offer(who) { return read(BOOK, `(get-offer '${who})`); }
function ask(amount, par, bps) { return (amount * par / PS) * (10000n - BigInt(bps)) / 10000n; }

async function main() {
  const tip = (await (await fetch(`${NODE}/extended/v1/block?limit=1`)).json()).results[0];
  let b = SimulationBuilder.new({ stacksNodeAPI: NODE }).useBlockHeight(tip.height).withSender(DEPLOYER);
  for (const bps of DISCOUNTS) b = b.addContractDeploy({ contract_name: rungName(bps), source_code: rungSource(bps) });
  b = b.addContractDeploy({ contract_name: 'mia-rung-0250-b', source_code: rungSource(250) });
  b = b.addContractDeploy({ contract_name: 'mia-rung-fake', source_code: rungSource(250).replace('(define-constant BPS u10000)', '(define-constant BPS u10001)') });
  b = b.addContractDeploy({ contract_name: 'mia-rung-dispatch', source_code: fs.readFileSync('contracts/rungs/mia-rung-dispatch.clar', 'utf8') });
  b = b.addContractDeploy({ contract_name: 'mia-rung-vote', source_code: fs.readFileSync('contracts/rungs/mia-rung-vote.clar', 'utf8') });
  b = b.addContractDeploy({ contract_name: 'sim-stx-send', source_code: '(define-public (send (amount uint) (to principal)) (stx-transfer? amount tx-sender to))\n' });
  sid = await b.run();
  report.url = `https://stxer.xyz/simulations/mainnet/${sid}`; report.parentHeight = tip.height; console.log(report.url); save();
  const res = await getSimulationResult(sid);
  for (const [i, s] of res.steps.entries()) {
    const t = s.Result?.Transaction?.Ok;
    check(`deploy #${i}`, t && !t.vm_error ? cvToString(deserializeCV(t.result)) : JSON.stringify(s.Result), function d(v) { return v === 'true' || v === '(ok true)'; });
  }
  check('contract-hash? = sha512/256 of source', await read(DISPATCH, `(contract-hash? '${R[250]})`), `(ok 0x${codeHash(rungSource(250))})`);
  check('10 rungs are rungs', (await Promise.all(DISCOUNTS.map(function r(x) { return read(DISPATCH, `(is-rung '${R[x]})`); }))).join(), Array(10).fill('true').join());
  check('duplicate 2.5% rung is a rung', await read(DISPATCH, `(is-rung '${DUP})`), 'true');
  check('modified rung is not a rung', await read(DISPATCH, `(is-rung '${FAKE})`), 'false');

  const a0 = await mia(A), b0 = await mia(B), c0 = await mia(C);
  await call('A dispatches 4M: 2M@2.5% 1M@5% 1M@15%', A, DISPATCH, 'deposit', [Cl.uint(4000000n * M), alloc([[R[250], 2000000n * M], [R[500], 1000000n * M], [R[1500], 1000000n * M]])], '(ok u4000000000000)');
  await call('B dispatches 3M@2.5%', B, DISPATCH, 'deposit', [Cl.uint(3000000n * M), alloc([[R[250], 3000000n * M]])]);
  await call('B deposits 1M straight into the duplicate 2.5% rung', B, DUP, 'deposit', [Cl.uint(1000000n * M)]);
  check('A spent 4M', a0 - (await mia(A)), 4000000n * M);
  await call('fake rung -> u29104', C, DISPATCH, 'deposit', [Cl.uint(M), alloc([[FAKE, M]])], '(err u29104)');
  await call('same rung twice -> u29105', C, DISPATCH, 'deposit', [Cl.uint(2n * M), alloc([[R[250], M], [R[250], M]])], '(err u29105)');
  await call('sum != total -> u29102', C, DISPATCH, 'deposit', [Cl.uint(3n * M), alloc([[R[250], M]])], '(err u29102)');
  await call('zero allocation -> u29103', C, DISPATCH, 'deposit', [Cl.uint(M), alloc([[R[250], M], [R[750], 0n]])], '(err u29103)');
  await call('over 10M in one rung -> u29001', C, DISPATCH, 'deposit', [Cl.uint(5000001n * M), alloc([[R[250], 5000001n * M]])], '(err u29001)');
  await call('place before par places nothing', C, DISPATCH, 'place', [rungs(ALL)], '(ok u0)');
  await call('C deposits then changes mind', C, R[250], 'deposit', [Cl.uint(M)]);
  await call('C leaves before close', C, DISPATCH, 'leave', [rungs([R[250]])], '(ok (tuple (mia u1000000) (stx u0)))');

  for (const who of APPROVERS) {
    if (uint(await read(DIRECT, `(get-signals '${PROPOSAL})`)) >= 2n) break;
    if ((await read(DIRECT, `(has-signalled '${PROPOSAL} '${who})`)) === 'true') continue;
    await call(`signal ${who}`, who, DIRECT, 'direct-execute', [p(PROPOSAL)]);
  }
  let last;
  for (const who of APPROVERS) if ((await read(DIRECT, `(has-signalled '${PROPOSAL} '${who})`)) === 'false') { last = who; break; }
  await call('vote-and-place with a fake rung -> u29204, no vote', last, VOTE, 'vote-and-place', [p(PROPOSAL), rungs([R[250], FAKE])], '(err u29204)');
  check('still not executed', await read(BASE, `(executed-at '${PROPOSAL})`), 'none');
  await call('last approver: vote-and-place executes and places 4 rungs', last, VOTE, 'vote-and-place', [p(PROPOSAL), rungs(ALL)], function v(x) { return x.includes('(placed u4)') && x.includes('(signals u3)'); });
  check('CCIP-028 executed', await read(BASE, `(executed-at '${PROPOSAL})`), function s(v) { return v.startsWith('(some'); });
  const par = uint(await read(BOOK, '(get-par-scaled)'));
  const o50 = await offer(R[250]), o200 = await offer(R[500]), o1500 = await offer(R[1500]), od = await offer(DUP);
  check('2.5% rung offer 5M at 97.5% par', `${field(o50, 'amount')}/${field(o50, 'ustx')}`, `${5000000n * M}/${ask(5000000n * M, par, 250)}`);
  check('5% rung offer 1M at 95% par', field(o200, 'ustx'), ask(1000000n * M, par, 500));
  check('15% rung offer 1M at 85% par', field(o1500, 'ustx'), ask(1000000n * M, par, 1500));
  check('duplicate 2.5% rung placed', field(od, 'amount'), 1000000n * M);
  check('empty rung not placed', await offer(R[750]), 'none');
  await call('deposit after close -> u29003', C, R[250], 'deposit', [Cl.uint(M)], '(err u29003)');
  await call('place again -> u29004', C, R[250], 'place', [], '(err u29004)');

  await call('bundler offers 1M at par', C, BOOK, 'place-offer', [Cl.uint(1000000n * M), Cl.uint(1000000n * M * par / PS)]);
  const ask50 = field(o50, 'ustx'), ask200 = field(o200, 'ustx'), ask1500 = field(o1500, 'ustx');
  const budget = ask1500 + ask200 + ask50 / 2n;
  await call('STX lands in the book', FUNDER, SEND, 'send', [Cl.uint(budget), p(BOOK)]);
  const c1 = await mia(C);
  await call('cross-book', C, BOOK, 'cross-book');
  check('bundler at par got nothing', await mia(C), c1);
  check('15% rung filled', await offer(R[1500]), 'none');
  check('5% rung filled', await offer(R[500]), 'none');
  const left50 = field(await offer(R[250]), 'amount');
  check('2.5% rung half filled', left50 > 2400000n * M && left50 < 2600000n * M, true);
  check('duplicate 2.5% rung untouched (later in queue)', field(await offer(DUP), 'amount'), 1000000n * M);

  const half = budget - ask1500 - ask200;
  const aS0 = await stx(A);
  await call('A claims across 3 rungs', A, DISPATCH, 'claim', [rungs([R[250], R[500], R[1500]])]);
  check('A STX = 15% + 5% fills + 2/5 of the 2.5% fill', (await stx(A)) - aS0, function n(d) { const e = ask1500 + ask200 + half * 2n / 5n; return d <= e && d >= e - 3n; });
  const aM0 = await mia(A);
  await call('A leaves 3 rungs', A, DISPATCH, 'leave', [rungs([R[250], R[500], R[1500]])]);
  check('A got 2/5 of the unfilled 2.5% MIA', (await mia(A)) - aM0, function n(d) { const e = left50 * 2n / 5n; return d <= e && d >= e - 1n; });
  check('2.5% rung re-placed for B', field(await offer(R[250]), 'amount'), function n(v) { return v === left50 - left50 * 2n / 5n; });
  await call('B leaves 2.5% + duplicate', B, DISPATCH, 'leave', [rungs([R[250], DUP])]);
  for (const r of [R[250], R[500], R[1500], DUP]) {
    const n = r.split('.')[1];
    check(`${n} MIA = 0`, await mia(r), 0n);
    check(`${n} STX = 0`, await stx(r), 0n);
    check(`${n} offer gone`, await offer(r), 'none');
  }
  check('A+B+C MIA = start - burned - bundler escrow', (await mia(A)) + (await mia(B)) + (await mia(C)), a0 + b0 + c0 - (7000000n * M - left50) - 1000000n * M);
  await call('C cancels bundler offer', C, BOOK, 'cancel-offer');
  report.status = 'passed'; save();
  console.log(`PASS ${report.checks.length}/${report.checks.length} ${report.url}`);
}
main().catch(function fail(e) { report.status = 'failed'; report.error = String(e.stack || e); save(); console.error(e); process.exitCode = 1; });
