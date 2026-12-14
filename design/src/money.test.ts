import { describe, expect, it } from 'vitest';
import { CURRENCIES, POPULAR, fmtMoney, fromStored, noMinor, toStored } from './money';

describe('money', () => {
  it('has every current currency, popular ones first', () => {
    expect(CURRENCIES.length).toBeGreaterThan(150);
    expect(POPULAR.slice(0, 4)).toEqual(['USD', 'EUR', 'GBP', 'JPY']);
    for (const c of ['VND', 'ISK', 'NZD', 'BRL', 'TRY', 'ZAR', 'MAD', 'PEN', 'COP', 'EGP']) expect(CURRENCIES.some((x) => x.code === c)).toBe(true);
  });

  it('currencies without cents are stored whole; others in cents', () => {
    expect(noMinor('JPY') && noMinor('KRW') && noMinor('VND') && noMinor('ISK') && noMinor('CLP')).toBe(true);
    expect(noMinor('USD') || noMinor('EUR') || noMinor('IDR')).toBe(false);
    expect(toStored(1500, 'JPY')).toBe(1500);
    expect(toStored(12.34, 'USD')).toBe(1234);
    expect(fromStored(1234, 'EUR')).toBe(12.34);
  });

  it('formats with the right symbol and decimals', () => {
    expect(fmtMoney(1500, 'JPY')).toContain('1,500');
    expect(fmtMoney(1234, 'USD')).toContain('12.34');
    expect(fmtMoney(undefined, 'USD')).toBeNull();
  });
});
