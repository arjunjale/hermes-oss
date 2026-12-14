import { describe, expect, it } from 'vitest';
import { hoursLabel, openFor, type WeekHours } from './hours';

// 2027-03-22 is a Monday.
const MON = '2027-03-22';
const TUE = '2027-03-23';
const SUN = '2027-03-21';
const week = (mon: [number, number][]): WeekHours => [[], mon, [], [], [], [], []];

describe('opening hours', () => {
  it('open for a visit inside the hours', () => {
    expect(openFor(week([[600, 1080]]), MON, 660, 90)).toBe(true);
  });
  it('closed if the visit runs past closing', () => {
    expect(openFor(week([[600, 1080]]), MON, 1020, 90)).toBe(false);
  });
  it('closed all day', () => {
    expect(openFor(week([[600, 1080]]), SUN, 660, 60)).toBe(false);
    expect(hoursLabel(week([[600, 1080]]), SUN)).toBe('Closed on Sundays');
  });
  it('hours past midnight count for the next morning', () => {
    const late = week([[1080, 1560]]); // Mon 18:00 – Tue 02:00
    expect(openFor(late, TUE, 60, 30)).toBe(true);
    expect(openFor(late, TUE, 150, 30)).toBe(false);
    expect(hoursLabel(late, MON)).toBe('Open 18:00–02:00');
  });
  it('split hours (lunch and dinner)', () => {
    const split = week([[690, 870], [1050, 1320]]);
    expect(openFor(split, MON, 720, 60)).toBe(true);
    expect(openFor(split, MON, 900, 60)).toBe(false);
    expect(hoursLabel(split, MON)).toBe('Open 11:30–14:30, 17:30–22:00');
  });
  it('unknown hours are not a problem', () => {
    expect(openFor(undefined, MON, 0, 60)).toBeNull();
  });
});
