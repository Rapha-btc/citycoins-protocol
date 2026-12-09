// ccd016 -> ccd015 end to end on a mainnet fork, one simulation:
//   CCIP-028 activation (3 real approvers) -> fund-from-treasury (0.9 sBTC)
//   -> the Jing window passes -> SWAPS vault router-swaps, one Bitcoin block apart
//   -> fuel-fair-book (vault STX -> book) -> 3 real MIA holders place offers
//   at or below par -> cross-book fills them best price first and burns the MIA.
// Offers are sized from the book's budget so the last one fills only partly.
// env: SWAPS (3), FORK_OFFSET (30), ZEST_LP_STX (0), CHUNK_SATS (1000000, via the ccip028 line)
import { harness, Cl, VAULT, BOOK, CALLER, TREASURY, MIA, SBTC, STX_HOLDER } from './_ccip028-fork.mjs';

// optional: before the swaps, a real STX whale adds ZEST_LP_STX to Zest pool 3
// (the router's Zest venue), split over the bins at tick(mid)-1, tick(mid), tick(mid)+1
const ZEST_LP = BigInt(process.env.ZEST_LP_STX || 0) * 1000000n;
const ZEST_POOL = 'SP2NK9P261ZN3ZG2M1DS68PCJCRDFZVFMPYA6ZEST.clmm-pool-v1';
const WSTX = 'SP1A27KFY4XERQCCRCARCYD1CC5N7M6688BSYADJ7.wstx';
const CHUNK = BigInt(process.env.CHUNK_SATS || 1000000);

const SWAPS = Number(process.env.SWAPS || 3);
const FUND = 90000000n;
const M = 1000000n; // micro per MIA
// real top MIA holders (Hiro holders list, Dec 9 2026); unsigned simulated senders
const SELLERS = [
  ['A', 'SP1FJ0MY8M18KZF43E85WJN48SDXYS1EC4BCQW02S', 9500n, 30n], // 95% of par, ~30% of budget
  ['B', 'SP22WH53NS94VR6N145ZX77BK4S0EWFBE41VW3Z6B', 9800n, 40n], // 98% of par, ~40%
  ['C', 'SP3HXJJMJQ06GNAZ8XWDN1QM48JEDC6PP6W3YZPZJ', 10000n, 80n], // at par, ~80% (fills partly)
];
const h = harness(process.env.SIM_RESULTS_DIR || 'simulations/results/ccd016-e2e-to-book');
const stx = async function stx(label, who) { return h.uint(await h.read(label, VAULT, `(stx-get-balance '${who})`)); };
const mia = async function mia(label, who) { return h.uint(await h.read(label, MIA, `(get-balance '${who})`)); };

async function zestBins(label, ticks) {
  let x = 0n, y = 0n;
  for (const t of ticks) {
    const v = await h.read(`${label} zest bin ${t}`, ZEST_POOL, `(get-bin-state u3 ${t})`);
    x += BigInt(v.match(/balance-x u(\d+)/)[1]); y += BigInt(v.match(/balance-y u(\d+)/)[1]);
  }
  return { x, y };
}

async function main() {
  if (CHUNK !== 1000000n) process.env.PROPOSAL_EDITS = JSON.stringify([['set-max-chunk-sats u1000000', `set-max-chunk-sats u${CHUNK}`]]);
  await h.setup({ offset: Number(process.env.FORK_OFFSET || 30) });
  const par1M = h.uint(await h.read('par: uSTX for 1M MIA', BOOK, `(get-par-ustx u${1000000n * M})`));
  console.log(`par ${Number(par1M) / 1e6} STX per 1M MIA`);

  // --- sBTC -> STX
  const t0 = await h.bal('treasury sBTC', TREASURY);
  if (t0 < FUND) await h.give(`top up treasury to ${FUND} sats`, FUND - t0);
  await h.call('fund-from-treasury', CALLER, VAULT, 'fund-from-treasury', [], function o(v) { return v.includes('(opened true)'); });
  await h.advance('advance 289 Bitcoin blocks (the 288-block Jing window passes)', 289);
  await h.read('window elapsed', VAULT, '(window-elapsed)', 'true');
  let ticks = [];
  if (ZEST_LP > 0n) {
    const key = process.env.FAKTORY_API_KEY || 'jc_e4d2e10396eef95215a7afd492f42d743a3325739d29200c2a28b256f778be01';
    const { data } = await h.json('https://faktory-dao-backend.vercel.app/api/auction/pyth-lazer-update?pair=sbtc-stx', { headers: { 'x-api-key': key } });
    // same tick the router derives: floor(log_1.01(sats per uSTX)), sats per uSTX = 1e10 / mid
    const tm = Math.floor(Math.log(1e10 / Number(data.mid)) / Math.log(1.01));
    ticks = [tm - 1, tm, tm + 1];
    h.report.zest = { mid: data.mid, tickMid: tm, ticks, lpUstx: ZEST_LP.toString() };
    const before = await zestBins('before LP', ticks);
    for (const t of ticks) {
      const dy = ZEST_LP / 3n;
      await h.call(`whale adds ${Number(dy) / 1e6} STX to Zest pool 3, bin ${t}`, STX_HOLDER, ZEST_POOL, 'add-to-position',
        [Cl.principal(SBTC), Cl.principal(WSTX), Cl.uint(3), Cl.int(t), Cl.uint(0), Cl.uint(dy), Cl.uint(0), Cl.uint(2n ** 127n), Cl.uint(0)]);
    }
    const after = await zestBins('after LP', ticks);
    console.log(`zest bins ${ticks.join(',')}: STX ${Number(before.y) / 1e6} -> ${Number(after.y) / 1e6}`);
  }
  for (let i = 1; i <= SWAPS; i++) {
    if (i > 1) await h.advance(`advance 1 Bitcoin block before swap ${i}`, 1);
    const z0 = ticks.length ? await zestBins(`before swap ${i}`, ticks) : null;
    const v0 = await h.bal(`vault sBTC before swap ${i}`, VAULT);
    const u = await h.update(`lazer ${i}`);
    await h.call(`router-swap ${i}`, CALLER, VAULT, 'router-swap', [u.cv]);
    const sold = v0 - await h.bal(`vault sBTC after swap ${i}`, VAULT);
    const z1 = ticks.length ? await zestBins(`after swap ${i}`, ticks) : null;
    const viaZest = z1 ? z1.x - z0.x : 0n;
    console.log(`swap ${i}: sold ${sold} sats, of which ${viaZest} into Zest (${z1 ? Number(z0.y - z1.y) / 1e6 : 0} STX out of Zest)`);
    (h.report.swaps ||= []).push({ sold: sold.toString(), viaZest: viaZest.toString() });
  }
  const vaultStx = await stx('vault STX after swaps', VAULT);

  // --- STX -> book
  await h.call('fuel-fair-book: vault STX -> ccd015 book', CALLER, VAULT, 'fuel-fair-book', [], function ok(v) { return v.startsWith('(ok') && v.includes(BOOK); });
  const budget = await stx('book STX budget', BOOK);
  h.check('book received the swap proceeds (less the Lazer fee float)', budget > 0n && budget <= vaultStx, true);

  // --- MIA holders offer at or below par
  const before = {};
  for (const [name, who, pctBps, share] of SELLERS) {
    const target = budget * share / 100n; // uSTX at par
    const amount = target * 1000000n * M / par1M; // micro-MIA worth `target` at par
    const ask = (amount * par1M / (1000000n * M)) * pctBps / 10000n;
    before[name] = { stx: await stx(`seller ${name} STX before`, who), amount, ask };
    await h.call(`seller ${name} places ${amount / M} MIA for ${Number(ask) / 1e6} STX (${Number(pctBps) / 100}% of par)`, who, BOOK, 'place-offer', [Cl.uint(amount), Cl.uint(ask)], '(ok true)');
  }
  const supply0 = h.uint(await h.read('MIA supply before', MIA, '(get-total-supply)'));

  // --- cross: best price first, MIA burned
  const r = await h.call('cross-book: fill offers best price first, burn the MIA', CALLER, BOOK, 'cross-book', []);
  console.log('cross-book', r.result);
  const supply1 = h.uint(await h.read('MIA supply after', MIA, '(get-total-supply)'));
  const acquired = h.uint(String(r.result).match(/acquired u\d+/)[0]);
  h.check('MIA supply fell by exactly what the book bought (burned)', (supply0 - supply1).toString(), acquired.toString());
  for (const [name, who] of SELLERS) {
    const got = (await stx(`seller ${name} STX after`, who)) - before[name].stx;
    console.log(`seller ${name}: received ${Number(got) / 1e6} STX of ${Number(before[name].ask) / 1e6} asked`);
    h.report[`seller${name}`] = { askedUstx: before[name].ask.toString(), receivedUstx: got.toString() };
  }
  await h.read('book after crossing', BOOK, '(get-info)');
  await h.read('offers left', BOOK, '(get-offer-book)').catch(function none() { return 'n/a'; });
  h.done();
}
main().catch(h.fail);
