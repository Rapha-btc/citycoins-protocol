import fs from 'node:fs';
import { Cl, cvToString, deserializeCV } from '@stacks/transactions';
import { SimulationBuilder, getSimulationResult, submitSimulationSteps, callContract } from 'stxer';

const NODE = process.env.STACKS_API_URL || 'http://77.42.3.101/stacks-api';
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
const RUNG = `${DEPLOYER}.mia-rung`, SEND = `${DEPLOYER}.sim-stx-send`;
const M = 1000000n;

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
const mia = async function mia(who) { return uint(await read(MIA, `(get-balance '${who})`)); };
const stx = async function stx(who) { return uint(await read(BOOK, `(stx-get-balance '${who})`)); };
const offer = async function offer() { return read(BOOK, `(get-offer '${RUNG})`); };

async function main() {
  const tip = (await (await fetch(`${NODE}/extended/v1/block?limit=1`)).json()).results[0];
  const rung = fs.readFileSync('contracts/rungs/mia-rung.clar', 'utf8');
  sid = await SimulationBuilder.new({ stacksNodeAPI: NODE }).useBlockHeight(tip.height).withSender(DEPLOYER)
    .addContractDeploy({ contract_name: 'mia-rung', source_code: rung })
    .addContractDeploy({ contract_name: 'sim-stx-send', source_code: '(define-public (send (amount uint) (to principal)) (stx-transfer? amount tx-sender to))\n' })
    .run();
  report.url = `https://stxer.xyz/simulations/mainnet/${sid}`; report.parentHeight = tip.height; console.log(report.url); save();
  const res = await getSimulationResult(sid);
  for (const [i, s] of res.steps.entries()) {
    const t = s.Result?.Transaction?.Ok;
    check(`deploy #${i}`, t && !t.vm_error ? cvToString(deserializeCV(t.result)) : JSON.stringify(s.Result), function d(v) { return v === 'true' || v === '(ok true)'; });
  }

  check('par before CCIP-028', await read(BOOK, '(get-par-scaled)'), 'u0');
  const a0 = await mia(A), b0 = await mia(B), c0 = await mia(C);
  await call('A deposits 4M before execution', A, RUNG, 'deposit', [Cl.uint(4000000n * M)]);
  await call('B deposits 3M before execution', B, RUNG, 'deposit', [Cl.uint(3000000n * M)]);
  await call('place before par -> u29005', C, RUNG, 'place', [], '(err u29005)');
  await call('over 10M cap -> u29001', C, RUNG, 'deposit', [Cl.uint(3000001n * M)], '(err u29001)');
  check('rung holds 7M', await mia(RUNG), 7000000n * M);

  for (const who of APPROVERS) {
    if ((await read(BASE, `(executed-at '${PROPOSAL})`)).startsWith('(some')) break;
    const r = await callContract(sid, { sender: who, contract: DIRECT, functionName: 'direct-execute', functionArgs: [Cl.principal(PROPOSAL)], fee: 0 });
    console.log(`signal ${who}: ${r.vmError || r.result}`);
  }
  check('CCIP-028 executed', await read(BASE, `(executed-at '${PROPOSAL})`), function s(v) { return v.startsWith('(some'); });
  const par = uint(await read(BOOK, '(get-par-scaled)'));
  check('par set', par > 0n, true);

  await call('anyone places the rung', C, RUNG, 'place');
  await call('place again -> u29004', C, RUNG, 'place', [], '(err u29004)');
  const o1 = await offer();
  const ask7 = (7000000n * M * par / 100000000n) * 9800n / 10000n;
  check('book offer = 7M', field(o1, 'amount'), 7000000n * M);
  check('ask = 98% of par', field(o1, 'ustx'), ask7);

  const bundleAmt = 1000000n * M, bundleAsk = bundleAmt * par / 100000000n;
  await call('bundler offers 1M at par', C, BOOK, 'place-offer', [Cl.uint(bundleAmt), Cl.uint(bundleAsk)]);
  const budget = ask7 / 2n;
  await call('funder sends half the rung ask to the book', FUNDER, SEND, 'send', [Cl.uint(budget), Cl.principal(BOOK)]);
  const c1 = await mia(C);
  await call('cross-book', C, BOOK, 'cross-book');
  check('bundler at par not filled', await mia(C), c1);
  check('bundler offer untouched', field(await read(BOOK, `(get-offer '${C})`), 'amount'), bundleAmt);
  const left = field(await offer(), 'amount');
  check('rung partially filled (~half)', left > 3400000n * M && left < 3600000n * M, true);
  const rstx = await stx(RUNG);
  check('rung got the budget', rstx, budget);

  const hA = await read(RUNG, `(get-holder '${A})`);
  check('A owed 4/7 of STX', field(hA, 'stx-owed'), budget * 4n / 7n);
  const aS0 = await stx(A);
  await call('A claims', A, RUNG, 'claim');
  check('A received 4/7', (await stx(A)) - aS0, function near(d) { return d >= budget * 4n / 7n - 1n && d <= budget * 4n / 7n; });

  await call('C deposits 1M after placement', C, RUNG, 'deposit', [Cl.uint(1000000n * M)]);
  check('book offer grew by 1M', field(await offer(), 'amount'), left + 1000000n * M);

  const bS0 = await stx(B);
  await call('B leaves', B, RUNG, 'leave');
  const bMia = (await mia(B)) - (b0 - 3000000n * M);
  check('B got ~3/7 of the unfilled MIA', bMia > 1400000n * M && bMia < 1600000n * M, true);
  check('B got 3/7 of the STX', (await stx(B)) - bS0, function near(d) { return d >= budget * 3n / 7n - 2n && d <= budget * 3n / 7n; });
  check('rung re-placed after B left', (await offer()).startsWith('(some'), true);

  await call('A leaves', A, RUNG, 'leave');
  await call('C leaves (last)', C, RUNG, 'leave');
  check('rung MIA = 0', await mia(RUNG), 0n);
  check('rung STX = 0', await stx(RUNG), 0n);
  check('rung offer gone', await offer(), 'none');
  check('total shares = 0', field(await read(RUNG, '(get-info)'), 'total-shares'), 0n);
  const burned = 7000000n * M - left;
  check('A+B+C MIA = start - burned', (await mia(A)) + (await mia(B)) + (await mia(C)), a0 + b0 + c0 - burned - bundleAmt);
  await call('C cancels bundler offer', C, BOOK, 'cancel-offer');
  report.status = 'passed'; save();
  console.log(`PASS ${report.checks.length}/${report.checks.length} ${report.url}`);
}
main().catch(function fail(e) { report.status = 'failed'; report.error = String(e.stack || e); save(); console.error(e); process.exitCode = 1; });
