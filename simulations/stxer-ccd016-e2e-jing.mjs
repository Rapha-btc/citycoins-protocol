// ccd016 -> ccd015 end to end through the PASSIVE Jing phase, one simulation:
//   CCIP-028 (3 real approvers; sets par) -> fund-from-treasury (0.9 sBTC)
//   -> jing-place: the whole batch rests on markets-sbtc-stx-jing-v6-5 at mid + 1 bp
//   -> (keeper settles the escrow if pending) -> a real STX holder takes on the market
//   MODE=jing : the taker buys the whole batch; the vault is empty
//   MODE=split: the taker buys ~TAKE_SATS; the window elapses; jing-reclaim brings the
//               rest home; vault router-swaps (one per Bitcoin block) sell it
//   -> fuel-fair-book: all STX proceeds (less the Lazer fee float) to the book
//   -> real MIA holders place offers at 95-100% of par, sized so their asks sum to
//      EXACTLY the book's budget -> cross-book fills every offer, spends 100%, burns the MIA.
// env: RECALL (0|1), MODE (jing|split|active), JING_BID_STX, ZEST_LP_STX, SWAPS,, TAKE_SATS (88500000), MAX_ROUTER_SWAPS (10), FORK_OFFSET (30)
import { harness, proposal, Cl, VAULT, BOOK, CALLER, TREASURY, MIA, MARKET, SBTC, DEP, STX_HOLDER } from './_ccip028-fork.mjs';

// MODE=active: no jing-place; after the window, JING_BID_STX rests as a bid on Jing (pegged at the mid)
// and ZEST_LP_STX goes into the Zest pool 3 bin at tick(mid); SWAPS vault router-swaps then route
// Jing -> Zest -> Bitflow DLMM (-> XYK/Velar)
const JING_BID = BigInt(process.env.JING_BID_STX || 700) * 1000000n;
const ZEST_LP = BigInt(process.env.ZEST_LP_STX || 700) * 1000000n;
const SWAPS = Number(process.env.SWAPS || 3);
const ZEST_POOL = 'SP2NK9P261ZN3ZG2M1DS68PCJCRDFZVFMPYA6ZEST.clmm-pool-v1';
const ZEST_WSTX = 'SP1A27KFY4XERQCCRCARCYD1CC5N7M6688BSYADJ7.wstx';

// RECALL=1: after the router stops, a DAO proposal (3 real approvers) recalls the unsold sBTC to the rewards treasury
const RECALL = process.env.RECALL === '1';
const RECALL_NAME = 'sim-recall-unsold-sbtc';
// BOOK_FILL_PCT<100: sellers only absorb that share of the budget (thin book);
// BOOK_RECALL=1: a DAO proposal then sends the leftover book STX to the mining treasury (dao-recall-stx)
const BOOK_FILL_PCT = BigInt(process.env.BOOK_FILL_PCT || 100);
const BOOK_RECALL = process.env.BOOK_RECALL === '1';
const BOOK_RECALL_NAME = 'sim-recall-book-stx';
const MINING_TREASURY = 'SP8A9HZ3PKST0S42VM9523Z9NV42SZ026V4K39WH.ccd002-treasury-mia-mining-v3';

const MODE = process.env.MODE || 'jing';
const TAKE_SATS = BigInt(process.env.TAKE_SATS || 88500000);
const MAX_ROUTER_SWAPS = Number(process.env.MAX_ROUTER_SWAPS || 10);
const FUND = 90000000n;
const WSTX = 'SM1793C4R5PZ4NS4VQ4WMP7SKKYVH8JZEWSZ9HCCR.token-stx-v-1-2'; // the market's token-y
const TAKER = process.env.TAKER || 'SP3HXJJMJQ06GNAZ8XWDN1QM48JEDC6PP6W3YZPZJ'; // real holder, ~1.6M liquid STX
const MAX_OFFER = 10000000n * 1000000n; // ccd015 MAX_PER_TRANSACTION: 10M MIA
const PAR_SCALE = 100000000n;
const HUGE = 999999999999999n;
const h = harness(process.env.SIM_RESULTS_DIR || `simulations/results/ccd016-e2e-jing-${MODE}`);
const stx = async function stx(label, who) { return h.uint(await h.read(label, VAULT, `(stx-get-balance '${who})`)); };
const okv = function okv(v) { return String(v).startsWith('(ok'); };
const KEY = process.env.FAKTORY_API_KEY || 'jc_e4d2e10396eef95215a7afd492f42d743a3325739d29200c2a28b256f778be01';
async function lazer() {
  const { data } = await h.json('https://faktory-dao-backend.vercel.app/api/auction/pyth-lazer-update?pair=sbtc-stx', { headers: { 'x-api-key': KEY } });
  return { cv: Cl.bufferFromHex(data.hex.replace(/^0x/, '')), mid: BigInt(data.mid) };
}
// real MIA holders with >= 10M MIA (standard principals only), live from Hiro
async function sellers() {
  const r = await h.json('https://api.hiro.so/extended/v1/tokens/ft/SP1H1733V5MZ3SZ9XRW9FKYGEZT0JDGEB8Y634C7R.miamicoin-token-v2::miamicoin/holders?limit=60');
  return r.results.filter(function s(x) { return !x.address.includes('.') && x.address !== TAKER && BigInt(x.balance) >= MAX_OFFER; }).map(function a(x) { return x.address; });
}

async function main() {
  await h.setup({ offset: Number(process.env.FORK_OFFSET || 30), extra: [
    ...(RECALL ? [[RECALL_NAME, proposal([`(contract-call? '${VAULT} dao-recall-sbtc)`])]] : []),
    ...(BOOK_RECALL ? [[BOOK_RECALL_NAME, proposal([`(contract-call? '${BOOK} dao-recall-stx)`])]] : []),
  ] });
  const parScaled = h.uint(await h.read('par-scaled (set by CCIP-028)', BOOK, '(get-par-scaled)'));
  h.report.mode = MODE;

  // --- fund
  const t0 = await h.bal('treasury sBTC', TREASURY);
  if (t0 < FUND) await h.give(`top up treasury to ${FUND} sats`, FUND - t0);
  await h.call('fund-from-treasury', CALLER, VAULT, 'fund-from-treasury', [], function o(v) { return v.includes('(opened true)'); });
  const batch = await h.bal('vault sBTC (the batch)', VAULT);

  if (MODE === 'active') {
    await h.advance('advance 289 Bitcoin blocks (window passes; nothing placed on Jing)', 289);
    let u0 = await lazer();
    await h.call(`a real STX holder bids ${Number(JING_BID) / 1e6} STX on Jing, pegged at the mid`, TAKER, MARKET, 'deposit-token-y',
      [Cl.uint(JING_BID), Cl.uint(HUGE), Cl.some(Cl.uint(0)), Cl.principal(WSTX), Cl.stringAscii('wstx')], okv);
    if (await h.read('bid pending?', MARKET, `(is-some (get-token-y-pending-deposit '${TAKER}))`) === 'true') {
      u0 = await lazer();
      await h.call('keeper settle-token-y-deposit (rests the bid)', CALLER, MARKET, 'settle-token-y-deposit', [Cl.principal(TAKER), u0.cv, Cl.principal(WSTX), Cl.stringAscii('wstx')], okv);
    }
    const tm = Math.floor(Math.log(1e10 / Number(u0.mid)) / Math.log(1.01));
    await h.call(`a whale adds ${Number(ZEST_LP) / 1e6} STX to Zest pool 3, bin ${tm} (the mid)`, STX_HOLDER, ZEST_POOL, 'add-to-position',
      [Cl.principal(SBTC), Cl.principal(ZEST_WSTX), Cl.uint(3), Cl.int(tm), Cl.uint(0), Cl.uint(ZEST_LP), Cl.uint(0), Cl.uint(2n ** 127n), Cl.uint(0)], okv);
    for (let i = 1; i <= SWAPS; i++) {
      if (i > 1) await h.advance(`advance 1 Bitcoin block before router-swap ${i}`, 1);
      const r = await h.call(`router-swap ${i}`, CALLER, VAULT, 'router-swap', [(await lazer()).cv], okv);
      // per-venue split (jing-in / zest-in / dlmm-in / xyk-in / velar-in) is in the router's smart-swap print event of this step
      console.log(`router-swap ${i}: ${String(r.result).match(/\(out u\d+\)|\(unsold u\d+\)/g)?.join(' ')}`);
    }
  }
  // --- passive phase: rest the whole batch on Jing
  if (MODE !== 'active') {
  let u = await lazer();
  await h.call('jing-place: the whole batch rests on Jing at mid + 1 bp', CALLER, VAULT, 'jing-place', [u.cv], okv);
  const pending = await h.read('vault deposit pending on the market?', MARKET, `(is-some (get-token-x-pending-deposit '${VAULT}))`);
  if (pending === 'true') {
    u = await lazer();
    await h.call('keeper settle-token-x-deposit (rests the escrow)', CALLER, MARKET, 'settle-token-x-deposit', [Cl.principal(VAULT), u.cv, Cl.principal(SBTC), Cl.stringAscii('sbtc-token')], okv);
  }
  u = await lazer();
  const wantSats = MODE === 'jing' ? batch : TAKE_SATS;
  // STX worth wantSats at the vault's ask (mid + 1 bp); +0.03% in jing mode (the market refuses a taker it cannot fill whole, u1017)
  const takeUstx = wantSats * u.mid * 10001n / 10000n / 10000000000n * (MODE === 'jing' ? 10003n : 10000n) / 10000n;
  const tk0 = await h.bal('taker sBTC before', TAKER);
  await h.call(`taker sells ${Number(takeUstx) / 1e6} STX on the Jing market (buys sBTC)`, TAKER, MARKET, 'swap',
    [Cl.uint(takeUstx), Cl.uint(HUGE), u.cv, Cl.principal(SBTC), Cl.stringAscii('sbtc-token'), Cl.principal(WSTX), Cl.stringAscii('wstx'), Cl.bool(false)], okv);
  const takerGot = (await h.bal('taker sBTC after', TAKER)) - tk0;
  const vaultStxJing = await stx('vault STX after the Jing fill', VAULT);
  console.log(`Jing: taker got ${takerGot} sats; vault STX ${Number(vaultStxJing) / 1e6}`);
  h.report.jing = { takerGotSats: takerGot.toString(), vaultStx: vaultStxJing.toString() };

  }
  // --- active phase (split only): reclaim the rest after the window, router-swap it
  if (MODE === 'split') {
    await h.advance('advance 289 Bitcoin blocks (the 288-block Jing window passes)', 289);
    await h.call('jing-reclaim: what Jing did not take comes home', CALLER, VAULT, 'jing-reclaim', [Cl.none()], okv);
    const home = await h.bal('vault sBTC back from Jing', VAULT);
    console.log(`reclaimed ${home} sats from Jing; router sells it`);
    h.report.reclaimed = home.toString();
    for (let i = 1; i <= MAX_ROUTER_SWAPS; i++) {
      const left = await h.bal(`vault sBTC before router-swap ${i}`, VAULT);
      if (left <= 72n) break; // ROUTER_SLACK_SATS
      if (i > 1) await h.advance(`advance 1 Bitcoin block before router-swap ${i}`, 1);
      // ERR_BELOW_FLOOR = nothing left inside 1% on the fork (no refill between blocks): stop
      const r = await h.call(`router-swap ${i}`, CALLER, VAULT, 'router-swap', [(await lazer()).cv], function okOrFloor(v) { return okv(v) || v === '(err u16047)'; });
      if (r.result === '(err u16047)') { console.log(`router-swap ${i}: ERR_BELOW_FLOOR, stop`); break; }
      console.log(`router-swap ${i}: ${String(r.result).match(/\(amount u\d+\)|\(out u\d+\)|\(unsold u\d+\)/g)?.join(' ')}`);
    }
  }
  if (RECALL) {
    const unsold = await h.bal('vault sBTC unsold before the recall', VAULT);
    const tr0 = await h.bal('rewards treasury sBTC before the recall', TREASURY);
    await h.signal3('DAO recall of the unsold sBTC (dao-recall-sbtc)', `${DEP}.${RECALL_NAME}`);
    h.check('vault sBTC after the recall', (await h.bal('vault sBTC after the recall', VAULT)).toString(), '0');
    h.check('rewards treasury got back exactly the unsold sBTC', ((await h.bal('rewards treasury sBTC after the recall', TREASURY)) - tr0).toString(), unsold.toString());
    console.log(`recalled ${unsold} sats to the rewards treasury`);
    h.report.recalledSats = unsold.toString();
  }
  const vaultSbtcEnd = await h.bal('vault sBTC at the end', VAULT);
  const vaultStx = await stx('vault STX before fuel', VAULT);

  // --- all proceeds to the book
  await h.call('fuel-fair-book: vault STX -> ccd015 book', CALLER, VAULT, 'fuel-fair-book', [], okv);
  const budget = await stx('book STX budget', BOOK);
  const kept = await stx('vault STX kept back (Lazer fee float)', VAULT);
  console.log(`book budget ${Number(budget) / 1e6} STX (vault had ${Number(vaultStx) / 1e6}, keeps ${Number(kept) / 1e6} fee float); vault sBTC left ${vaultSbtcEnd}`);

  // --- offers summing to exactly the budget (or BOOK_FILL_PCT of it: a thin book)
  const target = budget * BOOK_FILL_PCT / 100n;
  const who = await sellers();
  let remaining = target, n = 0;
  const offers = [];
  for (const owner of who) {
    if (remaining === 0n) break;
    const pct = 10000n - BigInt((n % 6) * 100); // 100%, 99%, ... 95% of par
    const maxAsk = MAX_OFFER * parScaled / PAR_SCALE * pct / 10000n;
    const ask = remaining < maxAsk ? remaining : maxAsk;
    // smallest amount whose par value covers ask at pct: ask * PAR_SCALE * 1e4 <= amount * par * pct
    let amount = (ask * PAR_SCALE * 10000n + parScaled * pct - 1n) / (parScaled * pct);
    if (amount < 100000n * 1000000n) amount = 100000n * 1000000n; // min deposit 100k MIA (asks even less: fine)
    if (amount > MAX_OFFER) amount = MAX_OFFER;
    await h.call(`seller ${++n} ${owner.slice(0, 8)}… offers ${Number(amount / 1000000n)} MIA for ${Number(ask) / 1e6} STX (${Number(pct) / 100}% of par)`, owner, BOOK, 'place-offer', [Cl.uint(amount), Cl.uint(ask)], '(ok true)');
    offers.push({ owner, amount, ask, before: await stx(`seller ${n} STX before`, owner) });
    remaining -= ask;
  }
  h.check(BOOK_FILL_PCT === 100n ? 'offers sum to exactly the budget' : `offers sum to exactly ${BOOK_FILL_PCT}% of the budget`, remaining.toString(), '0');
  const supply0 = h.uint(await h.read('MIA supply before', MIA, '(get-total-supply)'));
  const r = await h.call('cross-book: every offer filled, MIA burned', CALLER, BOOK, 'cross-book', [], okv);
  const acquired = BigInt(String(r.result).match(/acquired u(\d+)/)[1]);
  const spent = BigInt(String(r.result).match(/spent u(\d+)/)[1]);
  h.check(`cross-book spent ${BOOK_FILL_PCT}% of the budget`, spent.toString(), target.toString());
  const left = budget - target;
  h.check('book STX left', (await stx('book STX after', BOOK)).toString(), left.toString());
  h.check('no offers left on the book', await h.read('offer count after', BOOK, '(get-offer-count)'), 'u0');
  h.check('MIA supply fell by exactly what was bought (burned)', (supply0 - h.uint(await h.read('MIA supply after', MIA, '(get-total-supply)'))).toString(), acquired.toString());
  for (const [i, o] of offers.entries()) h.check(`seller ${i + 1} paid in full`, ((await stx(`seller ${i + 1} STX after`, o.owner)) - o.before).toString(), o.ask.toString());
  h.report.book = { budget: budget.toString(), spent: spent.toString(), burnedMia: acquired.toString(), offers: offers.length, left: left.toString() };
  if (BOOK_RECALL) {
    const m0 = await stx('mining treasury STX before the recall', MINING_TREASURY);
    await h.signal3('DAO recall of the unspent book STX (dao-recall-stx)', `${DEP}.${BOOK_RECALL_NAME}`);
    h.check('book STX after the recall', (await stx('book STX after the recall', BOOK)).toString(), '0');
    h.check('mining treasury got back exactly the unspent STX', ((await stx('mining treasury STX after the recall', MINING_TREASURY)) - m0).toString(), left.toString());
    h.report.book.recalledUstx = left.toString();
    console.log(`recalled ${Number(left) / 1e6} STX to the mining treasury`);
  }
  console.log(`cross-book: spent ${Number(spent) / 1e6} STX (${BOOK_FILL_PCT}%), burned ${Number(acquired / 1000000n)} MIA across ${offers.length} offers`);
  h.done();
}
main().catch(h.fail);
