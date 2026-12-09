// ccd016 -> ccd015 end to end on a mainnet fork, one simulation:
//   CCIP-028 activation (3 real approvers) -> fund-from-treasury (0.9 sBTC)
//   -> the Jing window passes -> SWAPS vault router-swaps, one Bitcoin block apart
//   -> fuel-fair-book (vault STX -> book) -> 3 real MIA holders place offers
//   at or below par -> cross-book fills them best price first and burns the MIA.
// Offers are sized from the book's budget so the last one fills only partly.
// env: SWAPS (3), FORK_OFFSET (30)
import { harness, Cl, VAULT, BOOK, CALLER, TREASURY, MIA } from './_ccip028-fork.mjs';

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

async function main() {
  await h.setup({ offset: Number(process.env.FORK_OFFSET || 30) });
  const par1M = h.uint(await h.read('par: uSTX for 1M MIA', BOOK, `(get-par-ustx u${1000000n * M})`));
  console.log(`par ${Number(par1M) / 1e6} STX per 1M MIA`);

  // --- sBTC -> STX
  const t0 = await h.bal('treasury sBTC', TREASURY);
  if (t0 < FUND) await h.give(`top up treasury to ${FUND} sats`, FUND - t0);
  await h.call('fund-from-treasury', CALLER, VAULT, 'fund-from-treasury', [], function o(v) { return v.includes('(opened true)'); });
  await h.advance('advance 289 Bitcoin blocks (the 288-block Jing window passes)', 289);
  await h.read('window elapsed', VAULT, '(window-elapsed)', 'true');
  for (let i = 1; i <= SWAPS; i++) {
    if (i > 1) await h.advance(`advance 1 Bitcoin block before swap ${i}`, 1);
    const u = await h.update(`lazer ${i}`);
    await h.call(`router-swap ${i}`, CALLER, VAULT, 'router-swap', [u.cv], function sold(v) { return v.includes('(unsold u0)'); });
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
