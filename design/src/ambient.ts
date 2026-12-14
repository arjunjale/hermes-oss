// The backdrop behind the glass cards: faint colour washes, drawn into canvases with dithering
// so they stay smooth (CSS gradients band: a faint colour over a big area has only a few dozen
// 8-bit steps). Two layers:
//   - static: the peach and mint washes, drawn once per window size and theme;
//   - glow: the blue wash, drawn once as an image and moved with the pointer (cheap, any size).
// The glow trails the pointer (each frame closes 6% of the distance). Reduce motion: it stays put.

type RGB = [number, number, number];
interface Wash {
  color: { light: RGB; dark: RGB };
  alpha: { light: number; dark: number };
  rx: number; // radii in rem
  ry: number;
}

const GLOW: Wash = { color: { light: [122, 150, 255], dark: [90, 110, 230] }, alpha: { light: 0.16, dark: 0.065 }, rx: 170, ry: 120 };
const STATIC: (Wash & { at: [number, number] })[] = [
  { color: { light: [255, 168, 120], dark: [200, 100, 60] }, alpha: { light: 0.11, dark: 0.03 }, rx: 180, ry: 130, at: [1, 1] },
  { color: { light: [140, 220, 190], dark: [40, 140, 110] }, alpha: { light: 0.08, dark: 0.025 }, rx: 150, ry: 110, at: [0.6, 0.2] },
];
const SCALE = 0.5; // canvas pixels per CSS pixel; the dither grain survives the 2x upscale
const GLOW_SCALE = 0.35; // the glow is huge; it's drawn once, smaller, and scaled up

/** Eased falloff: 1 at the centre, a soft shoulder, a long tail, 0 at the edge. */
const falloff = (d: number) => (d >= 1 ? 0 : (1 - d * d) ** 2.2);

function dark(): boolean {
  const probe = document.createElement('span');
  probe.style.color = 'light-dark(rgb(0, 0, 0), rgb(255, 255, 255))';
  probe.style.display = 'none';
  document.body.appendChild(probe);
  const c = getComputedStyle(probe).color;
  probe.remove();
  return c.includes('255');
}

/** Paint washes into an RGBA buffer (premultiplied-free alpha), with per-pixel dither. */
function paint(ctx: CanvasRenderingContext2D, w: number, h: number, washes: { cx: number; cy: number; rx: number; ry: number; rgb: RGB; a: number }[]) {
  const img = ctx.createImageData(w, h);
  const d = img.data;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      // Composite the washes "over" each other into one colour + alpha.
      let r = 0;
      let g = 0;
      let b = 0;
      let a = 0;
      for (const s of washes) {
        const dx = (x - s.cx) / s.rx;
        const dy = (y - s.cy) / s.ry;
        const k = falloff(Math.sqrt(dx * dx + dy * dy)) * s.a;
        if (k <= 0) continue;
        r = s.rgb[0] * k + r * (1 - k);
        g = s.rgb[1] * k + g * (1 - k);
        b = s.rgb[2] * k + b * (1 - k);
        a = k + a * (1 - k);
      }
      const i = (y * w + x) * 4;
      if (a <= 0) continue;
      // Un-premultiply, then dither each channel by up to half a step.
      d[i] = r / a + Math.random() - 0.5;
      d[i + 1] = g / a + Math.random() - 0.5;
      d[i + 2] = b / a + Math.random() - 0.5;
      d[i + 3] = a * 255 + Math.random() * 2 - 1;
    }
  }
  ctx.putImageData(img, 0, 0);
}

export function startAmbient() {
  const root = document.documentElement;
  const rem = () => parseFloat(getComputedStyle(root).fontSize) || 16;
  const host = document.createElement('div');
  host.className = 'ambient';
  host.setAttribute('aria-hidden', 'true');
  const still = document.createElement('canvas');
  const glow = document.createElement('canvas');
  glow.className = 'ambient-glow';
  host.append(still, glow);
  document.body.prepend(host);

  let gw = 0;
  let gh = 0;
  const draw = () => {
    const isDark = dark();
    const px = rem();
    // Static washes over the whole window.
    const w = Math.ceil(window.innerWidth * SCALE);
    const h = Math.ceil(window.innerHeight * SCALE);
    still.width = w;
    still.height = h;
    paint(
      still.getContext('2d')!,
      w,
      h,
      STATIC.map((s) => ({
        cx: s.at[0] * w,
        cy: s.at[1] * h,
        rx: s.rx * px * SCALE,
        ry: s.ry * px * SCALE,
        rgb: isDark ? s.color.dark : s.color.light,
        a: isDark ? s.alpha.dark : s.alpha.light,
      })),
    );
    // The glow: one big image, moved around with transforms.
    gw = Math.ceil(GLOW.rx * 2 * px * GLOW_SCALE);
    gh = Math.ceil(GLOW.ry * 2 * px * GLOW_SCALE);
    glow.width = gw;
    glow.height = gh;
    paint(glow.getContext('2d')!, gw, gh, [
      { cx: gw / 2, cy: gh / 2, rx: gw / 2, ry: gh / 2, rgb: isDark ? GLOW.color.dark : GLOW.color.light, a: isDark ? GLOW.alpha.dark : GLOW.alpha.light },
    ]);
    glow.style.width = `${gw / GLOW_SCALE}px`;
    glow.style.height = `${gh / GLOW_SCALE}px`;
    place();
  };

  // Pointer following.
  let tx = 0;
  let ty = 0;
  let x = 0;
  let y = 0;
  let raf = 0;
  const place = () => {
    glow.style.transform = `translate3d(${x * window.innerWidth - gw / GLOW_SCALE / 2}px, ${y * window.innerHeight - gh / GLOW_SCALE / 2}px, 0)`;
  };
  const frame = () => {
    x += (tx - x) * 0.06;
    y += (ty - y) * 0.06;
    place();
    raf = Math.abs(tx - x) + Math.abs(ty - y) > 0.0005 ? requestAnimationFrame(frame) : 0;
  };
  const reduce = () => root.classList.contains('reduce-motion') || matchMedia('(prefers-reduced-motion: reduce)').matches;
  window.addEventListener(
    'pointermove',
    (e) => {
      if (reduce()) return;
      tx = e.clientX / window.innerWidth;
      ty = e.clientY / window.innerHeight;
      if (!raf) raf = requestAnimationFrame(frame);
    },
    { passive: true },
  );

  // Redraw on resize and theme changes (system or preference).
  let timer = 0;
  const later = () => {
    window.clearTimeout(timer);
    timer = window.setTimeout(draw, 150);
  };
  window.addEventListener('resize', later);
  matchMedia('(prefers-color-scheme: dark)').addEventListener('change', later);
  new MutationObserver(later).observe(root, { attributes: true, attributeFilter: ['style'] });
  draw();
}
