import { describe, expect, it } from 'vitest';
import { convert, msToZoned, zoneAbbr, zonedToMs } from './zones';

describe('time zones', () => {
  it('round-trips a wall-clock time', () => {
    const ms = zonedToMs('2027-06-10', 18 * 60 + 30, 'America/Los_Angeles');
    expect(new Date(ms).toISOString()).toBe('2027-06-11T01:30:00.000Z');
    expect(msToZoned(ms, 'America/Los_Angeles')).toEqual({ date: '2027-06-10', min: 18 * 60 + 30 });
  });
  it('moves an SFO departure onto London time', () => {
    // 18:30 in San Francisco (PDT, UTC-7) is 02:30 the next day in London (BST, UTC+1).
    expect(convert('2027-06-10', 18 * 60 + 30, 'America/Los_Angeles', 'Europe/London')).toEqual({ date: '2027-06-11', min: 2 * 60 + 30 });
  });
  it('handles winter offsets and DST changes', () => {
    expect(convert('2027-01-10', 9 * 60, 'Europe/London', 'Asia/Tokyo')).toEqual({ date: '2027-01-10', min: 18 * 60 });
    // The night London springs forward (28 Mar 2027): 00:30 GMT is 09:30 in Tokyo.
    expect(convert('2027-03-28', 30, 'Europe/London', 'Asia/Tokyo')).toEqual({ date: '2027-03-28', min: 9 * 60 + 30 });
    expect(convert('2027-03-28', 3 * 60, 'Europe/London', 'UTC')).toEqual({ date: '2027-03-28', min: 2 * 60 });
  });
  it('names zones with letters, never GMT+0', () => {
    expect(zoneAbbr('Europe/London', '2027-02-06')).toBe('GMT');
    expect(zoneAbbr('Europe/London', '2027-07-01')).toBe('BST');
    expect(zoneAbbr('America/New_York', '2027-02-05')).toBe('EST');
    expect(zoneAbbr('America/Los_Angeles', '2027-07-01')).toBe('PDT');
    expect(zoneAbbr('Europe/Paris', '2027-02-06')).toBe('CET');
    expect(zoneAbbr('Asia/Tokyo', '2027-01-10')).toBe('JST');
    expect(zoneAbbr('Asia/Kolkata', '2027-01-10')).toBe('IST');
    expect(zoneAbbr('Europe/Istanbul', '2027-01-10')).toBe('TRT');
  });
});
