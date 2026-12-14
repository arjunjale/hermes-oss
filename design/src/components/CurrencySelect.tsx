import { CURRENCIES, POPULAR } from '../money';
import { Dropdown } from './Dropdown';

/** Popular currencies first, then all of them A to Z; the button shows just the code. */
export const currencyOptions = [
  ...CURRENCIES.filter((c) => POPULAR.includes(c.code)).map((c) => ({ value: c.code, label: c.label, short: c.code, group: 'Popular' })),
  ...CURRENCIES.filter((c) => !POPULAR.includes(c.code))
    .sort((a, b) => a.code.localeCompare(b.code))
    .map((c) => ({ value: c.code, label: c.label, short: c.code, group: 'All currencies' })),
];

/** Every currency, searchable. */
export function CurrencySelect({ value, onChange, className }: { value: string; onChange: (c: string) => void; className?: string }) {
  const known = CURRENCIES.some((c) => c.code === value);
  const options = known ? currencyOptions : [{ value, label: value, short: value, group: 'Popular' }, ...currencyOptions];
  return <Dropdown label="Currency" search minWidth={16} value={value} onChange={onChange} options={options} className={className} />;
}
