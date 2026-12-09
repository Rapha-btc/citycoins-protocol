// How much of a 0.01 sBTC chunk the live router (swap-router-sbtc-stx-jing-v6-1)
// sells at different slippage limits, on a fork of the current mainnet tip.
// One simulation per limit, so the runs do not see each other's price impact.
// Sender: a real sBTC holder. every venue on.
// Mid + signed update: Pyth Lazer via the fak.fun backend (FAKDAO_KEY); Jing leg on unless NO_JING. Nothing is broadcast.
import { Cl, cvToString, deserializeCV } from '@stacks/transactions';
import { SimulationBuilder, getSimulationResult } from 'stxer';
const NODE = process.env.STACKS_API_URL || 'https://api.hiro.so';
const SBTC_HOLDER = process.env.SBTC_HOLDER || 'SP2C7BCAP2NH3EYWCCVHJ6K0DMZBXDFKQ56KR7QN2';

const ROUTER = 'SPV9K21TBFAK4KNRJXF5DFP8N7W46G4V9RCJDC22.swap-router-sbtc-stx-jing-v6-1';
const AMOUNT = BigInt(process.env.AMOUNT || 1000000);
const LIMITS_BPS = (process.env.LIMITS_BPS || '100,150').split(',').map(Number);
const PRICE_SCALE = 10n ** 10n;

async function pythMid() {
  // Signed Pyth Lazer update + mid from the fak.fun backend (needs FAKDAO_KEY).
  const r = await fetch('https://faktory-dao-backend.vercel.app/api/auction/pyth-lazer-update?pair=sbtc-stx', { headers: { 'x-api-key': process.env.FAKDAO_KEY } });
  const d = (await r.json()).data;
  const mid = BigInt(d.mid);
  return { stxPerBtc: Number(mid) / 1e10 * 1e8 / 1e6, mid, hex: d.hex };
}

async function main() {
  const tip = process.env.SIM_BLOCK ? Number(process.env.SIM_BLOCK) : (await (await fetch(`${NODE}/extended/v1/block?limit=1`)).json()).results[0].height;
  const live = process.env.MID ? { mid: BigInt(process.env.MID), hex: null } : await pythMid();
  const { mid, hex } = live; const stxPerBtc = Number(mid) / 1e10 * 1e8 / 1e6;
  console.log(`fork tip ${tip} · Pyth ${stxPerBtc.toFixed(0)} STX/BTC · chunk ${AMOUNT} sats`);
  for (const bps of LIMITS_BPS) {
    const limit = mid * BigInt(10000 - bps) / 10000n;
    const sid = await SimulationBuilder.new({ stacksNodeAPI: NODE })
      .useBlockHeight(tip)
      .withSender(SBTC_HOLDER)
      .addContractCall({
        contract_id: ROUTER,
        function_name: 'smart-swap-sbtc-for-stx',
        function_args: [Cl.uint(AMOUNT), Cl.uint(limit), (process.env.NO_JING || !hex) ? Cl.none() : Cl.some(Cl.bufferFromHex(hex)), Cl.uint(mid), Cl.uint(0)],
      })
      .run();
    const res = await getSimulationResult(sid);
    const tx = res.steps.map((s) => s.Result?.Transaction).filter(Boolean).pop();
    const ok = tx?.Ok ?? tx?.Err;
    const out = ok?.result ? cvToString(deserializeCV(ok.result)) : JSON.stringify(ok).slice(0, 300);
    const grab = (k) => (out.match(new RegExp(`\\(${k} u(\\d+)\\)`)) || [])[1];
    const venues = ['jing', 'zest', 'dlmm', 'xyk', 'velar'].map((v) => `${v} ${grab(`${v}-in`) ?? '?'}`).join(' · ');
    const unsold = grab('unsold');
    const sold = unsold !== undefined ? AMOUNT - BigInt(unsold) : null;
    console.log(`\n${bps / 100}%: sold ${sold ?? '?'} of ${AMOUNT} sats (${venues}) · STX out ${grab('out') ?? '?'}`);
    console.log(`  https://stxer.xyz/simulations/mainnet/${sid}`);
    if (sold === null) console.log('  raw:', out.slice(0, 400));
  }
}
main().catch((e) => { console.error(e); process.exitCode = 1; });
