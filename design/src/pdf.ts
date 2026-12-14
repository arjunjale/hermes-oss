// Itinerary PDF, built in the browser with pdf-lib.
// Layout: cover (hero, numbers, day strip, at a glance) → tight connections and bookings →
// one page (or more) per day as a timeline of plan cards → ideas (optional) → attachment index →
// the attachments themselves (images re-encoded to JPEG, PDFs merged page by page).
import { PDFDocument, StandardFonts, rgb, type PDFFont, type PDFImage, type PDFPage, type RGB } from 'pdf-lib';
import type { Attachment, Booking, BookingType, Item, Kind, TripState } from './types';
import { fmtDay, fmtDur, fmtTime, tripDays } from './time';
import { canSeeCode, cityFor, dayModel, gapLabel, hotels, lastNight, whoLabel } from './model';
import { fromStored, noMinor } from './money';
import { PDF_COLOR, kindLabel } from './kinds';
import { getFile } from './files';
import { mdToPlain } from './markdown';

export interface ExportOptions {
  notes: boolean;
  ideas: boolean;
  attachments: boolean;
}

// ---------- page and palette ----------

const W = 612; // US Letter, points
const H = 792;
const M = 48;
const CW = W - 2 * M;
const BOTTOM = 62;
const TIME_W = 52; // timeline: time column
const CARD_X = M + TIME_W + 14;
const CARD_W = W - M - CARD_X;

type C = [number, number, number];
const hexC = (h: string): C => [parseInt(h.slice(1, 3), 16) / 255, parseInt(h.slice(3, 5), 16) / 255, parseInt(h.slice(5, 7), 16) / 255];
const col = (c: C): RGB => rgb(c[0], c[1], c[2]);
/** Mix a colour toward white: t = 0 is the colour, 1 is white. */
const tint = (c: C, t: number): RGB => rgb(c[0] + (1 - c[0]) * t, c[1] + (1 - c[1]) * t, c[2] + (1 - c[2]) * t);
/** Mix toward black: t = 0 is the colour, 1 is black. */
const shade = (c: C, t: number): RGB => rgb(c[0] * (1 - t), c[1] * (1 - t), c[2] * (1 - t));

const INK = col(hexC('#16171b'));
const INK2 = col(hexC('#52555e'));
const INK3 = col(hexC('#9a9ca5'));
const RULE = col(hexC('#e6e7eb'));
const PAPER2 = col(hexC('#f5f6f8')); // soft panel
const NIGHT = col(hexC('#14161c')); // cover band
const DANGER_C = hexC('#e5484d');
const DANGER = col(DANGER_C);
const LINK = col(hexC('#2279dc'));
const WHITE = rgb(1, 1, 1);
const kc = (k: Kind): C => hexC(PDF_COLOR[k] ?? '#a1a1aa');

const BOOKING_LABEL: Record<BookingType, string> = {
  flight: 'Flights', train: 'Trains', hotel: 'Stays', restaurant: 'Restaurants', ticket: 'Tickets', car: 'Car hire',
};
const BOOKING_ORDER: BookingType[] = ['flight', 'train', 'hotel', 'car', 'restaurant', 'ticket'];

function money(cents?: number, cur?: string) {
  if (cents == null || !cur) return '';
  const v = fromStored(cents, cur);
  try {
    return new Intl.NumberFormat('en-US', { style: 'currency', currency: cur, maximumFractionDigits: noMinor(cur) ? 0 : 2 }).format(v);
  } catch {
    return `${v} ${cur}`;
  }
}

// ---------- drawing ----------

class Writer {
  page!: PDFPage;
  y = 0;
  continued: string | null = null;
  private chars: Set<number>;

  constructor(
    readonly doc: PDFDocument,
    readonly reg: PDFFont,
    readonly bold: PDFFont,
    readonly mono: PDFFont,
  ) {
    this.chars = new Set(reg.getCharacterSet());
  }

  newPage() {
    this.page = this.doc.addPage([W, H]);
    this.y = H - M;
    if (this.continued) {
      this.text(this.continued.toUpperCase(), M, this.y - 8, 7.5, this.bold, INK3, 0.8);
      this.y -= 28;
    }
  }

  ensure(h: number) {
    if (this.y - h < BOTTOM) this.newPage();
  }

  /** Standard PDF fonts are WinAnsi only; anything else (e.g. Japanese) becomes '?'. */
  clean(s: string) {
    return [...s.normalize('NFC')]
      .map((c) => (c === '→' ? '›' : c))
      .map((c) => (this.chars.has(c.codePointAt(0)!) ? c : c === '\n' ? ' ' : '?'))
      .join('');
  }

  width(s: string, size: number, font = this.reg, spacing = 0) {
    const t = this.clean(s);
    return font.widthOfTextAtSize(t, size) + spacing * Math.max(0, t.length - 1);
  }

  text(s: string, x: number, y: number, size: number, font = this.reg, color = INK, spacing = 0) {
    const t = this.clean(s);
    if (!spacing) {
      this.page.drawText(t, { x, y, size, font, color });
      return;
    }
    // Letter-spaced caps (kickers): draw glyph by glyph.
    let cx = x;
    for (const ch of t) {
      this.page.drawText(ch, { x: cx, y, size, font, color });
      cx += font.widthOfTextAtSize(ch, size) + spacing;
    }
  }

  right(s: string, xRight: number, y: number, size: number, font = this.reg, color = INK) {
    this.text(s, xRight - this.width(s, size, font), y, size, font, color);
  }

  fit(s: string, size: number, maxW: number, font = this.reg) {
    let t = this.clean(s);
    if (font.widthOfTextAtSize(t, size) <= maxW) return t;
    while (t.length > 1 && font.widthOfTextAtSize(`${t}...`, size) > maxW) t = t.slice(0, -1);
    return `${t.trimEnd()}...`;
  }

  wrap(s: string, size: number, maxW: number, font = this.reg): string[] {
    const out: string[] = [];
    for (const para of this.clean(s.replace(/\r/g, '')).split('\n')) {
      let line = '';
      for (const word of para.split(/\s+/).filter(Boolean)) {
        const next = line ? `${line} ${word}` : word;
        if (font.widthOfTextAtSize(next, size) <= maxW) {
          line = next;
          continue;
        }
        if (line) out.push(line);
        let w = word;
        while (font.widthOfTextAtSize(w, size) > maxW) {
          let n = w.length;
          while (n > 1 && font.widthOfTextAtSize(w.slice(0, n), size) > maxW) n--;
          out.push(w.slice(0, n));
          w = w.slice(n);
        }
        line = w;
      }
      out.push(line);
    }
    return out.filter((l, i, a) => l || i < a.length - 1);
  }

  /** Rounded rectangle; (x, top) is the top-left corner. */
  box(x: number, top: number, w: number, h: number, r: number, fill: RGB, opts: { border?: RGB; opacity?: number } = {}) {
    r = Math.min(r, w / 2, h / 2);
    const p = `M ${r} 0 H ${w - r} A ${r} ${r} 0 0 1 ${w} ${r} V ${h - r} A ${r} ${r} 0 0 1 ${w - r} ${h} H ${r} A ${r} ${r} 0 0 1 0 ${h - r} V ${r} A ${r} ${r} 0 0 1 ${r} 0 Z`;
    this.page.drawSvgPath(p, {
      x, y: top, color: fill, opacity: opts.opacity ?? 1,
      ...(opts.border ? { borderColor: opts.border, borderWidth: 0.6 } : {}),
    });
  }

  dot(x: number, y: number, r: number, fill: RGB, opacity = 1) {
    this.page.drawCircle({ x, y, size: r, color: fill, opacity });
  }

  line(x1: number, y1: number, x2: number, y2: number, color = RULE, thickness = 0.6, dash?: number[]) {
    this.page.drawLine({ start: { x: x1, y: y1 }, end: { x: x2, y: y2 }, thickness, color, dashArray: dash });
  }

  /** Small rounded pill with text; returns its width. */
  pill(s: string, x: number, baseline: number, size: number, fill: RGB, color: RGB, font = this.bold, padX = 5) {
    const w = this.width(s, size, font) + padX * 2;
    this.box(x, baseline + size * 0.95, w, size + 6, (size + 6) / 2, fill);
    this.text(s, x + padX, baseline, size, font, color);
    return w;
  }

  /** Section title with a hairline under it. */
  section(title: string, sub?: string) {
    this.ensure(60);
    this.y -= 6;
    this.text(title, M, this.y - 16, 16, this.bold);
    if (sub) this.right(sub, W - M, this.y - 15, 9, this.reg, INK3);
    this.y -= 28;
    this.line(M, this.y, W - M, this.y);
    this.y -= 16;
  }
}

interface Entry {
  label: string;
  att: Attachment;
  item: Item;
  where: string;
  kind: 'pdf' | 'image' | 'other' | 'failed';
  pages: number;
  pdf?: PDFDocument;
  jpg?: { bytes: Uint8Array; w: number; h: number };
  note?: string;
}

async function toJpeg(blob: Blob): Promise<{ bytes: Uint8Array; w: number; h: number }> {
  const bmp = await createImageBitmap(blob); // applies EXIF orientation
  const scale = Math.min(1, 2000 / Math.max(bmp.width, bmp.height));
  const c = document.createElement('canvas');
  c.width = Math.round(bmp.width * scale);
  c.height = Math.round(bmp.height * scale);
  const ctx = c.getContext('2d')!;
  ctx.fillStyle = '#fff';
  ctx.fillRect(0, 0, c.width, c.height);
  ctx.drawImage(bmp, 0, 0, c.width, c.height);
  bmp.close();
  const out = await new Promise<Blob>((res, rej) => c.toBlob((b) => (b ? res(b) : rej(new Error('encode failed'))), 'image/jpeg', 0.86));
  return { bytes: new Uint8Array(await out.arrayBuffer()), w: c.width, h: c.height };
}

const ext = (name: string) => (name.includes('.') ? name.split('.').pop()!.toUpperCase() : 'file');
const dayLabel = (d: string) => (d ? `${fmtDay(d).weekday} ${fmtDay(d).date}` : 'unscheduled');

/**
 * `me` is the person exporting: confirmation codes on bookings they're not on print as
 * "private", the same rule the app and server apply.
 */
export async function buildItineraryPdf(
  state: TripState, opts: ExportOptions, me: string, progress: (s: string) => void = () => {},
): Promise<Uint8Array> {
  const doc = await PDFDocument.create();
  doc.setTitle(`${state.trip.name}: itinerary`);
  doc.setCreator('Hermes');
  const w = new Writer(
    doc,
    await doc.embedFont(StandardFonts.Helvetica),
    await doc.embedFont(StandardFonts.HelveticaBold),
    await doc.embedFont(StandardFonts.Courier),
  );

  const days = tripDays(state.trip);
  const models = new Map(days.map((d) => [d, dayModel(state, d)]));
  const scheduled = days.flatMap((d) => models.get(d)!.placed.map((p) => p.item));
  const ideas = Object.values(state.items)
    .filter((i) => i.day == null)
    .sort((a, b) => b.votes.length - a.votes.length);
  const dayIndex = (d: string) => days.indexOf(d) + 1;
  const bookings = Object.values(state.bookings).sort((a, b) => `${a.startDate}${a.startTime}`.localeCompare(`${b.startDate}${b.startTime}`));

  const entries: Entry[] = [];
  if (opts.attachments) {
    for (const item of [...scheduled, ...(opts.ideas ? ideas : [])]) {
      for (const att of item.attachments ?? []) {
        entries.push({
          label: `A${entries.length + 1}`, att, item, kind: 'other', pages: 0,
          where: item.day ? `Day ${dayIndex(item.day)} · ${item.title}` : `Idea · ${item.title}`,
        });
      }
    }
  }
  const labelOf = new Map(entries.map((e) => [e.att.id, e.label]));

  // ================= cover =================
  progress('Laying out the cover');
  w.newPage();
  const BAND = 318;
  w.page.drawRectangle({ x: 0, y: H - BAND, width: W, height: BAND, color: NIGHT });
  // Soft colour glows in the band, from the trip's own categories.
  const kindsUsed = (['food', 'culture', 'sights', 'nature', 'nightlife', 'shopping'] as Kind[])
    .map((k) => [k, scheduled.filter((i) => i.kind === k).length] as const)
    .sort((a, b) => b[1] - a[1]);
  // Many faint discs give a smooth falloff; both glows stay inside the band.
  const glow = (k: Kind, x: number, y: number, r: number) => {
    for (let i = 28; i >= 1; i--) w.dot(x, y, (r * i) / 28, col(kc(k)), 0.012);
  };
  glow(kindsUsed[0]?.[0] ?? 'sights', W - 90, H - 110, 200);
  glow(kindsUsed[1]?.[0] ?? 'culture', 120, H - BAND + 130, 120);

  const first = fmtDay(days[0]);
  const last = fmtDay(days[days.length - 1]);
  const route = routeOf(state, days);
  let y = H - 78;
  w.text(`TRAVEL ITINERARY  ·  ${days.length} DAYS`, M, y, 8, w.bold, tint([1, 1, 1], 0.4), 1.6);
  y -= 46;
  for (const line of w.wrap(state.trip.name, 36, CW, w.bold).slice(0, 2)) {
    w.text(line, M, y, 36, w.bold, WHITE);
    y -= 40;
  }
  y += 6;
  w.text(`${first.weekday} ${first.date} – ${last.weekday} ${last.date} ${days[days.length - 1].slice(0, 4)}`, M, y, 13, w.reg, tint([1, 1, 1], 0.15));
  y -= 20;
  if (route.length > 1) {
    w.text(w.fit(route.join('  ›  '), 11, CW), M, y, 11, w.bold, tint([1, 1, 1], 0.3));
    y -= 18;
  }
  // Traveler chips.
  y = H - BAND + 34;
  let x = M;
  for (const m of state.members) {
    const name = w.fit(m.name, 9.5, 120, w.bold);
    const cw = 22 + w.width(name, 9.5, w.bold) + 10;
    if (x + cw > W - M) break;
    w.box(x, y + 13, cw, 22, 11, rgb(1, 1, 1), { opacity: 0.1 });
    const mc = hexC(m.color && /^#[0-9a-f]{6}$/i.test(m.color) ? m.color : '#52525b');
    w.dot(x + 11, y + 2, 8, col(mc));
    w.text((m.name[0] ?? '?').toUpperCase(), x + 11 - w.width((m.name[0] ?? '?').toUpperCase(), 8, w.bold) / 2, y - 1, 8, w.bold, WHITE);
    w.text(name, x + 23, y - 1, 9.5, w.bold, WHITE);
    x += cw + 6;
  }

  // Numbers.
  w.y = H - BAND - 24;
  const stats: [string, string][] = [
    [String(days.length), 'days'],
    [String(scheduled.length), 'plans'],
    [String(bookings.length), 'bookings'],
    [String(ideas.length), ideas.length === 1 ? 'idea' : 'ideas'],
  ];
  const tileW = (CW - 3 * 10) / 4;
  stats.forEach(([n, l], i) => {
    const tx = M + i * (tileW + 10);
    w.box(tx, w.y, tileW, 54, 9, PAPER2);
    w.text(n, tx + 12, w.y - 30, 22, w.bold);
    w.text(l, tx + 12, w.y - 44, 8.5, w.reg, INK2);
  });
  w.y -= 72;

  // Day strip: one bar per day, stacked by category.
  const counts = days.map((d) => models.get(d)!.placed.map((p) => p.item.kind));
  const max = Math.max(3, ...counts.map((c) => c.length));
  const stripH = 46;
  const gap = days.length > 20 ? 2 : 4;
  const barW = (CW - gap * (days.length - 1)) / days.length;
  const order: Kind[] = ['sights', 'culture', 'nature', 'food', 'nightlife', 'shopping', 'stay', 'transit', 'note'];
  counts.forEach((kinds, i) => {
    const bx = M + i * (barW + gap);
    const base = w.y - stripH;
    if (!kinds.length) {
      w.box(bx, base + 6, barW, 6, 2, PAPER2);
    } else {
      let by = base;
      for (const k of order) {
        const n = kinds.filter((x) => x === k).length;
        if (!n) continue;
        const h = (n / max) * stripH;
        w.page.drawRectangle({ x: bx, y: by, width: barW, height: Math.max(1, h - 0.8), color: col(kc(k)) });
        by += h;
      }
    }
    if (days.length <= 31) {
      const label = String(Number(days[i].slice(8)));
      w.text(label, bx + barW / 2 - w.width(label, 6.5) / 2, base - 10, 6.5, w.reg, INK3);
    }
  });
  w.y -= stripH + 30;

  // At a glance.
  w.section('At a glance', `${days.length} days`);
  for (const d of days) {
    const items = models.get(d)!.placed.map((p) => p.item);
    w.ensure(30);
    const f = fmtDay(d);
    const top = w.y;
    if (dayIndex(d) % 2 === 1) w.box(M - 6, top + 6, CW + 12, 28, 6, PAPER2);
    const num = String(dayIndex(d));
    w.text(num, M + 12 - w.width(num, 11, w.bold) / 2, top - 11, 11, w.bold);
    w.text(`${f.weekday} ${f.date}`, M + 30, top - 7, 9.5, w.bold);
    w.text(cityFor(state, d), M + 30, top - 18, 8, w.reg, INK3);
    const titles = items.map((i) => i.title).join('  ·  ') || 'Nothing planned yet';
    w.text(w.fit(titles, 8.5, CW - 150), M + 108, top - 12, 8.5, w.reg, items.length ? INK2 : INK3);
    w.right(`${items.length}`, W - M, top - 12, 9, w.bold, INK3);
    w.y -= 30;
  }

  // ================= tight connections and bookings =================
  const tight = days.flatMap((d) => {
    const m = models.get(d)!;
    const out = m.gaps
      .filter((g) => g.warn)
      .map((g) => ({ d, text: `${state.items[g.fromId].title} ${fmtDur(g.short)} too close to ${state.items[g.toId].title}`, sub: gapLabel(state, g) }));
    if (m.conflicts.size) out.push({ d, text: `${m.conflicts.size} plans overlap`, sub: '' });
    return out;
  });
  if (tight.length || bookings.length) {
    progress('Listing bookings');
    w.continued = null;
    w.newPage();
  }
  if (tight.length) {
    const rowH = 30;
    const boxH = 40 + tight.length * rowH;
    w.ensure(boxH + 10);
    w.box(M, w.y, CW, boxH, 12, tint(DANGER_C, 0.92));
    w.text('Tight connections', M + 16, w.y - 24, 12, w.bold, shade(DANGER_C, 0.25));
    w.right(`${tight.length}`, W - M - 16, w.y - 24, 11, w.bold, DANGER);
    let ty = w.y - 46;
    for (const t of tight) {
      w.dot(M + 20, ty + 3, 2.5, DANGER);
      w.text(w.fit(t.text, 9.5, CW - 130, w.bold), M + 30, ty, 9.5, w.bold, INK);
      w.right(`Day ${dayIndex(t.d)} · ${dayLabel(t.d)}`, W - M - 16, ty, 8.5, w.reg, INK2);
      if (t.sub) w.text(w.fit(t.sub, 8, CW - 60), M + 30, ty - 11, 8, w.reg, INK2);
      ty -= rowH;
    }
    w.y -= boxH + 22;
  }

  if (bookings.length) {
    w.section('Bookings', `${bookings.length} booked`);
    for (const type of BOOKING_ORDER) {
      const group = bookings.filter((b) => b.type === type);
      if (!group.length) continue;
      w.ensure(70);
      w.text(BOOKING_LABEL[type].toUpperCase(), M, w.y - 8, 7.5, w.bold, INK3, 1.2);
      w.y -= 20;
      for (const b of group) bookingCard(w, state, b, me);
      w.y -= 6;
    }
  }

  // ================= days =================
  for (const d of days) {
    progress(`Writing day ${dayIndex(d)}`);
    const f = fmtDay(d);
    const m = models.get(d)!;
    w.continued = null;
    w.newPage();
    const city = cityFor(state, d);
    const accent = m.placed.length ? kc(m.placed.map((p) => p.item.kind).find((k) => k !== 'transit' && k !== 'stay' && k !== 'note') ?? 'sights') : hexC('#9a9ca5');
    // Header.
    w.pill(`DAY ${dayIndex(d)}`, M, w.y - 9, 8, col(accent), WHITE, w.bold, 7);
    if (city) w.text(city.toUpperCase(), M + w.width(`DAY ${dayIndex(d)}`, 8, w.bold) + 22, w.y - 9, 8, w.bold, INK3, 1.2);
    w.right(`${m.placed.length} ${m.placed.length === 1 ? 'plan' : 'plans'}`, W - M, w.y - 9, 9, w.reg, INK3);
    w.y -= 44;
    w.text(`${f.long}`, M, w.y, 24, w.bold);
    w.y -= 20;
    const night = hotels(state).find((h) => h.startDate <= d && d <= lastNight(h));
    const out = hotels(state).find((h) => h.endDate === d);
    const stay = [out && `Check out of ${out.title}${out.endTime ? ` by ${out.endTime}` : ''}`, night && `Staying at ${night.title}`].filter(Boolean).join('   ·   ');
    if (stay) {
      w.text(w.fit(stay, 9.5, CW), M, w.y, 9.5, w.reg, INK2);
      w.y -= 14;
    }
    w.y -= 8;
    w.line(M, w.y, W - M, w.y);
    w.y -= 22;
    w.continued = `Day ${dayIndex(d)} · ${f.weekday} ${f.date} · continued`;

    if (!m.placed.length) {
      w.box(M, w.y, CW, 60, 12, PAPER2);
      w.text('Nothing planned yet.', M + 18, w.y - 34, 11, w.reg, INK3);
      continue;
    }

    m.placed.forEach(({ item }, idx) => {
      // What comes before this plan: travel, or a tight connection. When it isn't from the plan
      // just above (different people coming from different places), say who and from where.
      const prev = idx > 0 ? m.placed[idx - 1].item.id : '';
      for (const gp of m.gaps.filter((g) => g.toId === item.id && (g.warn || g.travel))) {
        w.ensure(22);
        const tx = CARD_X + 10;
        const who = gp.who.length ? `${whoLabel(state, gp.who)}: ` : '';
        const from = gp.fromId !== prev ? ` from ${state.items[gp.fromId]?.title ?? 'the plan before'}` : '';
        if (gp.warn) {
          w.pill(w.fit(`TIGHT  ·  ${gapLabel(state, gp)}${from}`, 7.5, CARD_W - 30, w.bold), tx, w.y - 6, 7.5, tint(DANGER_C, 0.88), shade(DANGER_C, 0.2), w.bold, 7);
        } else if (gp.travel) {
          const t = `${who}${gp.travel.minutes} min ${gp.travel.mode}${gp.travel.source === 'estimate' ? ' (est.)' : ''}${from}`;
          w.line(tx + 2, w.y - 3, tx + 2, w.y - 9, INK3, 0.8);
          w.text(w.fit(t, 8, CARD_W - 30), tx + 9, w.y - 9, 8, w.reg, INK2);
        }
        w.y -= 18;
      }
      planCard(w, state, item, opts, labelOf, me, idx === m.placed.length - 1);
    });
    if (night) {
      w.ensure(30);
      w.y -= 4;
      w.text(`Tonight  ·  ${night.title}`, CARD_X, w.y - 8, 9, w.bold, INK2);
      w.y -= 20;
    }
  }

  // ================= ideas =================
  if (opts.ideas && ideas.length) {
    progress('Listing ideas');
    w.continued = null;
    w.newPage();
    w.section('Ideas', `${ideas.length} not on the schedule yet`);
    w.continued = 'Ideas · continued';
    const colW = (CW - 12) / 2;
    for (let i = 0; i < ideas.length; i += 2) {
      const pair = ideas.slice(i, i + 2);
      const hs = pair.map((it) => ideaHeight(w, it, colW));
      const h = Math.max(...hs);
      w.ensure(h + 12);
      pair.forEach((it, k) => ideaCard(w, state, it, M + k * (colW + 12), w.y, colW, h));
      w.y -= h + 12;
    }
  }

  // ================= attachments =================
  if (entries.length) {
    for (const [i, e] of entries.entries()) {
      progress(`Reading attachment ${i + 1} of ${entries.length}`);
      try {
        const blob = await getFile(e.att.id);
        if (!blob) throw new Error('missing');
        if (e.att.mime === 'application/pdf') {
          e.pdf = await PDFDocument.load(await blob.arrayBuffer(), { ignoreEncryption: true });
          e.kind = 'pdf';
          e.pages = e.pdf.getPageCount();
        } else if (e.att.mime.startsWith('image/')) {
          e.jpg = await toJpeg(blob);
          e.kind = 'image';
          e.pages = 1;
        } else {
          e.note = `${ext(e.att.name)} file, listed only`;
        }
      } catch {
        e.kind = 'failed';
        e.pages = 0;
        e.note = e.att.mime.startsWith('image/') ? `${ext(e.att.name)} image could not be decoded` : 'could not be read';
      }
    }

    // Index pages: fixed row height, so page numbers are known before drawing.
    const ROW = 34;
    const firstRows = Math.floor((H - M - 66 - BOTTOM) / ROW);
    const nextRows = Math.floor((H - M - 28 - BOTTOM) / ROW);
    const indexPages = entries.length <= firstRows ? 1 : 1 + Math.ceil((entries.length - firstRows) / nextRows);
    let pageNo = doc.getPageCount() + indexPages + 1;
    const startPage = entries.map((e) => {
      const p = e.pages ? pageNo : null;
      pageNo += e.pages;
      return p;
    });

    w.continued = null;
    w.newPage();
    w.section('Attachments', `${entries.length} files`);
    w.continued = 'Attachments · continued';
    entries.forEach((e, i) => {
      w.ensure(ROW);
      const top = w.y;
      w.pill(e.label, M, top - 10, 7.5, PAPER2, INK2, w.bold, 6);
      w.text(w.fit(e.att.name, 10, CW - 150, w.bold), M + 38, top - 9, 10, w.bold);
      w.text(w.fit(e.note ? `${e.where} · ${e.note}` : e.where, 8.5, CW - 150), M + 38, top - 21, 8.5, w.reg, e.note ? DANGER : INK2);
      w.right(startPage[i] ? `page ${startPage[i]}` : 'not included', W - M, top - 9, 9, w.reg, INK3);
      w.y -= ROW;
    });

    const stamped: { page: PDFPage; label: string }[] = [];
    for (const [i, e] of entries.entries()) {
      progress(`Adding attachment ${i + 1} of ${entries.length}`);
      if (e.kind === 'image' && e.jpg) {
        const img: PDFImage = await doc.embedJpg(e.jpg.bytes);
        w.continued = null;
        w.newPage();
        w.pill(e.label, M, w.y - 10, 7.5, PAPER2, INK2, w.bold, 6);
        w.text(w.fit(e.att.name, 12, CW - 50, w.bold), M + 38, w.y - 10, 12, w.bold);
        w.text(w.fit(e.where, 9, CW - 40), M + 38, w.y - 24, 9, w.reg, INK2);
        const boxTop = w.y - 42;
        const boxH = boxTop - BOTTOM;
        const s = Math.min(CW / img.width, boxH / img.height);
        const iw = img.width * s;
        const ih = img.height * s;
        w.page.drawImage(img, { x: M + (CW - iw) / 2, y: boxTop - ih, width: iw, height: ih });
      } else if (e.kind === 'pdf' && e.pdf) {
        const pages = await doc.copyPages(e.pdf, e.pdf.getPageIndices());
        pages.forEach((p, k) => {
          doc.addPage(p);
          stamped.push({ page: p, label: `${e.label} · ${e.att.name} · ${k + 1}/${pages.length}` });
        });
      }
    }

    // Merged pages get a small label on a white chip, since their margins are unknown.
    const total = doc.getPageCount();
    const stampSet = new Set(stamped.map((s) => s.page));
    for (const { page, label } of stamped) {
      const n = doc.getPages().indexOf(page) + 1;
      const t = w.fit(`${label} · page ${n} of ${total}`, 7, page.getWidth() - 40);
      const tw = w.reg.widthOfTextAtSize(t, 7);
      page.drawRectangle({ x: 14, y: 8, width: tw + 10, height: 13, color: WHITE, opacity: 0.9 });
      page.drawText(t, { x: 19, y: 12, size: 7, font: w.reg, color: INK2 });
    }
    footers(w, state, stampSet);
  } else {
    footers(w, state, new Set());
  }

  progress('Saving');
  return doc.save();
}

/** Cities in the order you visit them (a city needs two plans to count). */
function routeOf(state: TripState, days: string[]): string[] {
  const seq: string[] = [];
  for (const d of days) {
    for (const { item } of dayModel(state, d).placed) {
      if (item.kind === 'transit' || item.kind === 'note') continue;
      const c = item.city || (item.placeId ? state.places[item.placeId]?.city : '') || '';
      if (c) seq.push(c);
    }
  }
  const count = new Map<string, number>();
  seq.forEach((c) => count.set(c, (count.get(c) ?? 0) + 1));
  const out: string[] = [];
  for (const c of seq) if ((count.get(c) ?? 0) >= 2 && out[out.length - 1] !== c) out.push(c);
  return out;
}

function footers(w: Writer, state: TripState, skip: Set<PDFPage>) {
  const pages = w.doc.getPages();
  pages.forEach((p, i) => {
    if (skip.has(p)) return;
    p.drawLine({ start: { x: M, y: 44 }, end: { x: W - M, y: 44 }, thickness: 0.5, color: RULE });
    const right = `${i + 1} / ${pages.length}`;
    p.drawText(w.fit(state.trip.name, 8, CW - 80), { x: M, y: 30, size: 8, font: w.bold, color: INK3 });
    p.drawText(right, { x: W - M - w.reg.widthOfTextAtSize(right, 8), y: 30, size: 8, font: w.reg, color: INK3 });
  });
}

/** A booking: tinted card with the category colour, dates, details, and the code in a pill. */
function bookingCard(w: Writer, state: TripState, b: Booking, me: string) {
  const owner = Object.values(state.items).find((i) => i.bookingId === b.id);
  const k = kc(owner?.kind ?? 'transit');
  const forWho = b.travelers.length && b.travelers.length < state.members.length ? `for ${whoLabel(state, b.travelers)}` : 'everyone';
  const when = b.startDate === b.endDate || !b.endDate
    ? `${dayLabel(b.startDate)}${b.startTime ? ` · ${b.startTime}` : ''}${b.endTime ? `–${b.endTime}` : ''}`
    : `${dayLabel(b.startDate)}${b.startTime ? ` ${b.startTime}` : ''}  ›  ${dayLabel(b.endDate)}${b.endTime ? ` ${b.endTime}` : ''}`;
  const details = [b.provider, forWho, money(b.costCents, b.currency), b.cancelBy ? `free cancellation until ${fmtDay(b.cancelBy).date}` : ''].filter(Boolean).join('  ·  ');
  const h = 50;
  w.ensure(h + 8);
  const top = w.y;
  w.box(M, top, CW, h, 10, tint(k, 0.93));
  w.box(M, top, 4, h, 2, col(k));
  w.text(w.fit(b.title, 11, CW - 190, w.bold), M + 16, top - 18, 11, w.bold);
  w.text(w.fit(when, 9, CW - 190), M + 16, top - 31, 9, w.reg, INK);
  w.text(w.fit(details, 8, CW - 40), M + 16, top - 42, 8, w.reg, INK2);
  const visible = canSeeCode(b, me);
  const code = visible ? b.confirmation || 'no code' : 'PRIVATE';
  const font = visible && b.confirmation ? w.mono : w.bold;
  const size = visible && b.confirmation ? 10 : 7.5;
  const pw = w.width(code, size, font) + 16;
  w.box(W - M - pw - 12, top - 12, pw, 20, 6, WHITE, { border: tint(k, 0.7) });
  w.text(code, W - M - pw - 12 + 8, top - 25.5, size, font, visible ? INK : INK3);
  w.y -= h + 8;
}

/** One plan on a day page: time on the left, a tinted card in the category colour. */
function planCard(w: Writer, state: TripState, item: Item, opts: ExportOptions, labelOf: Map<string, string>, me: string, lastOfDay: boolean) {
  const place = item.placeId ? state.places[item.placeId] : undefined;
  const booking = item.bookingId ? state.bookings[item.bookingId] : undefined;
  const k = kc(item.kind);
  const inner = CARD_W - 28;
  const title = w.wrap(item.title, 12, inner - (booking ? 110 : 0), w.bold);
  const where = place ? [place.name, place.area].filter(Boolean).join(', ') : item.city ?? '';
  const metaParts = [kindLabel(item.kind), where, money(item.costCents ?? booking?.costCents, item.currency ?? booking?.currency)].filter(Boolean);
  const meta = w.wrap(metaParts.join('  ·  '), 8.5, inner);
  const bookLine = booking
    ? w.wrap([`Booked${booking.provider ? ` with ${booking.provider}` : ''}`, booking.travelers.length && booking.travelers.length < state.members.length ? `for ${whoLabel(state, booking.travelers)}` : ''].filter(Boolean).join('  ·  '), 8.5, inner)
    : [];
  const link = item.link ? w.wrap(item.link, 8, inner) : [];
  const notes = opts.notes && item.notes ? w.wrap(mdToPlain(item.notes), 9, inner - 10) : [];
  const atts = (item.attachments ?? []).map((a) => (labelOf.has(a.id) ? `${labelOf.get(a.id)} ${a.name}` : a.name));
  const attLines = atts.length ? w.wrap(`Attached: ${atts.join(', ')}`, 8, inner) : [];
  const h = 16 + title.length * 15 + meta.length * 11 + bookLine.length * 11 + link.length * 10 + (notes.length ? notes.length * 12 + 10 : 0) + attLines.length * 10 + 6;

  w.ensure(h + 10);
  const top = w.y;
  // Time column and the timeline thread.
  if (item.startMin != null) {
    w.right(fmtTime(item.startMin), M + TIME_W, top - 15, 11, w.bold);
    w.right(fmtDur(item.durationMin), M + TIME_W, top - 27, 8, w.reg, INK3);
  }
  const tx = CARD_X - 7;
  w.dot(tx, top - 12, 3.2, col(k));
  if (!lastOfDay) w.line(tx, top - 18, tx, top - h - 12, RULE, 1);

  // Card.
  w.box(CARD_X, top, CARD_W, h, 10, tint(k, 0.92));
  let y = top - 18;
  for (const l of title) {
    w.text(l, CARD_X + 14, y, 12, w.bold, shade(k, 0.55));
    y -= 15;
  }
  if (booking) {
    const visible = canSeeCode(booking, me);
    const code = visible ? booking.confirmation || 'booked' : 'PRIVATE';
    const font = visible && booking.confirmation ? w.mono : w.bold;
    const size = visible && booking.confirmation ? 9 : 7;
    const pw = w.width(code, size, font) + 14;
    w.box(CARD_X + CARD_W - pw - 10, top - 9, pw, 17, 5, WHITE);
    w.text(code, CARD_X + CARD_W - pw - 10 + 7, top - 21, size, font, visible ? INK : INK3);
  }
  y += 1;
  for (const l of meta) {
    w.text(l, CARD_X + 14, y, 8.5, w.reg, INK2);
    y -= 11;
  }
  for (const l of bookLine) {
    w.text(l, CARD_X + 14, y, 8.5, w.reg, INK2);
    y -= 11;
  }
  for (const l of link) {
    w.text(l, CARD_X + 14, y, 8, w.reg, LINK);
    y -= 10;
  }
  if (notes.length) {
    y -= 4;
    const nh = notes.length * 12 + 6;
    w.box(CARD_X + 10, y + 11, CARD_W - 20, nh, 6, WHITE, { opacity: 0.7 });
    for (const l of notes) {
      w.text(l, CARD_X + 16, y, 9, w.reg, INK);
      y -= 12;
    }
    y -= 6;
  }
  for (const l of attLines) {
    w.text(l, CARD_X + 14, y, 8, w.reg, INK3);
    y -= 10;
  }
  w.y = top - h - 10;
}

function ideaHeight(w: Writer, it: Item, colW: number) {
  const t = w.wrap(it.title, 10.5, colW - 24, w.bold).length;
  const n = it.notes ? Math.min(3, w.wrap(mdToPlain(it.notes), 8.5, colW - 24).length) : 0;
  return 22 + t * 13 + 12 + n * 11;
}

function ideaCard(w: Writer, state: TripState, it: Item, x: number, top: number, colW: number, h: number) {
  const k = kc(it.kind);
  w.box(x, top, colW, h, 10, tint(k, 0.92));
  let y = top - 18;
  for (const l of w.wrap(it.title, 10.5, colW - 60, w.bold)) {
    w.text(l, x + 12, y, 10.5, w.bold, shade(k, 0.55));
    y -= 13;
  }
  if (it.votes.length) w.pill(`${it.votes.length} ${it.votes.length === 1 ? 'vote' : 'votes'}`, x + colW - 54, top - 18, 7, WHITE, INK2, w.bold, 6);
  const place = it.placeId ? state.places[it.placeId] : undefined;
  w.text(w.fit([kindLabel(it.kind), fmtDur(it.durationMin), place?.name ?? it.city ?? ''].filter(Boolean).join('  ·  '), 8, colW - 24), x + 12, y, 8, w.reg, INK2);
  y -= 12;
  if (it.notes) {
    for (const l of w.wrap(mdToPlain(it.notes), 8.5, colW - 24).slice(0, 3)) {
      w.text(l, x + 12, y, 8.5, w.reg, INK);
      y -= 11;
    }
  }
}

export function pdfFileName(state: TripState) {
  const slug = state.trip.name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'trip';
  return `${slug}-itinerary.pdf`;
}
