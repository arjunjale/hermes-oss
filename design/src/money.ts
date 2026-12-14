// Money: every current currency (from the settings schema, generated from ISO 4217 via Intl).
// Amounts are stored in minor units (costCents), except for currencies that have none.
import { SCHEMA } from './settings';

export const CURRENCIES: { code: string; label: string }[] = (SCHEMA.trip.find((s) => s.key === 'currency')?.options ?? []).map((o) => ({
  code: String(o.value),
  label: o.label,
}));
export const POPULAR = CURRENCIES.slice(0, 20).map((c) => c.code);

// ISO 4217 currencies with no minor unit: stored as whole amounts. Never change an entry,
// or stored amounts would be read 100x off.
const ZERO_DECIMAL = new Set(['BIF', 'CLP', 'DJF', 'GNF', 'ISK', 'JPY', 'KMF', 'KRW', 'PYG', 'RWF', 'UGX', 'UYI', 'VND', 'VUV', 'XAF', 'XOF', 'XPF']);
export const noMinor = (currency?: string) => !!currency && ZERO_DECIMAL.has(currency);

export const toStored = (amount: number, currency: string) => Math.round(noMinor(currency) ? amount : amount * 100);
export const fromStored = (cents: number, currency?: string) => (noMinor(currency) ? cents : cents / 100);

/** Formatted for people, with the currency's usual decimals. */
export function fmtMoney(cents?: number, currency?: string): string | null {
  if (cents == null || !currency) return null;
  try {
    return new Intl.NumberFormat(undefined, { style: 'currency', currency }).format(fromStored(cents, currency));
  } catch {
    return `${fromStored(cents, currency)} ${currency}`;
  }
}
