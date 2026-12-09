// ccd016 vault, end to end on a mainnet fork: deploy book + vault + ccip028
// (its set-slippage-bps / set-max-chunk-sats lines changed per run), 3 real
// approvers execute it, the treasury funds the vault (topped up to 0.9 sBTC
// from a real holder if short), the 288-block Jing window passes, then the vault's own router-swap
// runs SWAPS times, one Bitcoin block apart, each with a fresh Pyth Lazer update.
// Nobody else trades on the fork, so later swaps see no restocking (pessimistic).
// env: SLIP_BPS (100), CHUNK_SATS (1000000), SWAPS (3), FORK_OFFSET (30)
import { harness, VAULT, CALLER, TREASURY } from './_ccip028-fork.mjs';

const SLIP = Number(process.env.SLIP_BPS || 100);
const CHUNK = BigInt(process.env.CHUNK_SATS || 1000000);
const SWAPS = Number(process.env.SWAPS || 3);
const FUND = 90000000n;
const h = harness(process.env.SIM_RESULTS_DIR || `simulations/results/ccd016-vault-depth-${SLIP}-${CHUNK}`);

async function main() {
  // the real ccip028 proposal, with its slippage / chunk lines changed for this run
  const edits = [];
  if (SLIP !== 100) edits.push(['set-slippage-bps u100', `set-slippage-bps u${SLIP}`]);
  if (CHUNK !== 1000000n) edits.push(['set-max-chunk-sats u1000000', `set-max-chunk-sats u${CHUNK}`]);
  if (edits.length) process.env.PROPOSAL_EDITS = JSON.stringify(edits);
  await h.setup({ offset: Number(process.env.FORK_OFFSET || 30) });
  const t0 = await h.bal('treasury sBTC', TREASURY);
  if (t0 < FUND) await h.give(`top up treasury to ${FUND} sats`, FUND - t0);
  await h.call('fund-from-treasury', CALLER, VAULT, 'fund-from-treasury', [], function o(v) { return v.includes('(opened true)'); });
  await h.advance('advance 289 Bitcoin blocks (the 288-block Jing window passes)', 289);
  await h.read('window elapsed', VAULT, '(window-elapsed)', 'true');
  const start = await h.bal('vault sBTC after funding', VAULT);
  h.report.config = { slippageBps: SLIP, chunkSats: CHUNK.toString(), swaps: SWAPS, funded: start.toString() };
  const sold = [];
  for (let i = 1; i <= SWAPS; i++) {
    if (i > 1) await h.advance(`advance 1 Bitcoin block before swap ${i}`, 1);
    const before = await h.bal(`vault sBTC before swap ${i}`, VAULT);
    const u = await h.update(`lazer ${i}`);
    const r = await h.call(`router-swap ${i}`, CALLER, VAULT, 'router-swap', [u.cv], function any() { return true; });
    const after = await h.bal(`vault sBTC after swap ${i}`, VAULT);
    const s = before - after;
    sold.push(s.toString());
    console.log(`swap ${i}: sold ${s} sats · result ${String(r.result ?? r).slice(0, 160)}`);
  }
  h.report.sold = sold;
  h.done();
}
main().catch(h.fail);
