import fs from 'node:fs';
import { createHash } from 'node:crypto';

export const DISCOUNTS = [250, 500, 750, 1000, 1500, 2000, 2500, 3000, 3500, 3750];
const DIR = 'contracts/rungs';
const template = fs.readFileSync(`${DIR}/mia-rung.clar`, 'utf8');

export function rungName(bps) { return `mia-rung-${String(bps).padStart(4, '0')}`; }
export function rungSource(bps) { return template.replace('(define-constant DISCOUNT_BPS u50)', `(define-constant DISCOUNT_BPS u${bps})`); }
export function codeHash(src) { return createHash('sha512-256').update(src).digest('hex'); }

if (process.argv[1] && process.argv[1].endsWith('gen-mia-rungs.mjs')) {
  const hashes = [];
  for (const bps of DISCOUNTS) {
    const src = rungSource(bps);
    fs.writeFileSync(`${DIR}/${rungName(bps)}.clar`, src);
    hashes.push(codeHash(src));
    console.log(rungName(bps), codeHash(src));
  }
  const list = `(define-constant RUNG_HASHES (list\n${hashes.map(function h(x) { return `  0x${x}`; }).join('\n')}\n))`;
  for (const dp of [`${DIR}/mia-rung-dispatch.clar`, `${DIR}/mia-rung-vote.clar`]) {
    fs.writeFileSync(dp, fs.readFileSync(dp, 'utf8').replace(/\(define-constant RUNG_HASHES \(list[^)]*\)\)/s, list));
  }
}
