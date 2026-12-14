import { describe, expect, it } from 'vitest';
import { mdToPlain } from './markdown';

describe('mdToPlain', () => {
  it('drops formatting marks', () => {
    expect(mdToPlain('Meet at **Kaminarimon**, bring *cash* and `IC card`. ~~Old plan~~')).toBe('Meet at Kaminarimon, bring cash and IC card. Old plan');
  });
  it('keeps lists and checklists readable', () => {
    expect(mdToPlain('## Packing\n\n- [ ] Passport\n- [x] Adapter\n- Snacks\n1. First')).toBe('Packing\n\n[ ] Passport\n[x] Adapter\n• Snacks\n1. First');
  });
  it('shows link targets once', () => {
    expect(mdToPlain('[Menu](https://ex.com/menu) and https://ex.com')).toBe('Menu (https://ex.com/menu) and https://ex.com');
  });
  it('unescapes and leaves plain notes alone', () => {
    expect(mdToPlain('5 \\* 3 = 15')).toBe('5 * 3 = 15');
    expect(mdToPlain("Leo's in, Maya maybe")).toBe("Leo's in, Maya maybe");
  });
});
