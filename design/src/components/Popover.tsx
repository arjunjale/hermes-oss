import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react';
import { motion } from 'framer-motion';
import { clamp, remPx } from '../time';

interface Props {
  /** CSS selector of the element the popover belongs to (a block, a list row, a month pill). */
  anchor: string | null;
  /** Re-measure when these change (the anchor may move after an edit). */
  deps: unknown[];
  /** Called on a press outside the popover (and outside its anchor, which toggles it instead). */
  onDismiss?: () => void;
  children: ReactNode;
}

/**
 * Floats next to whatever was clicked: to its right, else its left, else over it.
 * Follows the anchor while the board or list scrolls. On phones CSS turns it into a bottom sheet.
 */
export function Popover({ anchor, deps, onDismiss, children }: Props) {
  const ref = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState<{ left: number; top: number; side: string } | null>(null);

  useLayoutEffect(() => {
    let raf = 0;
    // Keep measuring for a moment: the anchor may appear or move just after opening (a section expanding).
    const until = performance.now() + 500;
    const follow = () => {
      update();
      if (performance.now() < until) raf2 = requestAnimationFrame(follow);
    };
    let raf2 = 0;
    const update = () => {
      cancelAnimationFrame(raf);
      raf = requestAnimationFrame(() => {
        const box = ref.current;
        if (!box) return;
        const W = window.innerWidth;
        const H = window.innerHeight;
        const m = remPx() * 0.5;
        const gap = remPx() * 0.6;
        const minTop = remPx() * 3.75; // below the top bar
        const pw = box.offsetWidth;
        const ph = box.offsetHeight;
        const el = anchor ? document.querySelector(anchor) : null;
        let next: { left: number; top: number; side: string };
        if (!el) {
          next = { left: W - pw - m * 2, top: minTop, side: 'none' };
        } else {
          const r = el.getBoundingClientRect();
          let left = r.right + gap;
          let side = 'right';
          if (left + pw > W - m) {
            left = r.left - gap - pw;
            side = 'left';
          }
          if (left < m) {
            // Wide anchor (e.g. Day view): sit over its right end.
            left = clamp(r.right - pw - gap, m, W - pw - m);
            side = 'over';
          }
          next = { left, top: clamp(r.top - m, minTop, Math.max(minTop, H - ph - m)), side };
        }
        setPos((p) => (p && Math.abs(p.left - next.left) < 1 && Math.abs(p.top - next.top) < 1 ? p : next));
      });
    };
    follow();
    const ro = new ResizeObserver(update);
    if (ref.current) ro.observe(ref.current);
    window.addEventListener('resize', update);
    document.addEventListener('scroll', update, true);
    return () => {
      cancelAnimationFrame(raf);
      cancelAnimationFrame(raf2);
      ro.disconnect();
      window.removeEventListener('resize', update);
      document.removeEventListener('scroll', update, true);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [anchor, ...deps]);

  // Close on a press anywhere else. Not on the anchor (clicking it again toggles), and not in
  // layers that belong to the moment (dialogs, menus, the calendar, toasts).
  const dismiss = useRef(onDismiss);
  dismiss.current = onDismiss;
  useEffect(() => {
    const down = (e: PointerEvent) => {
      const t = e.target as Element | null;
      if (!t || !dismiss.current || ref.current?.contains(t)) return;
      if (anchor && t.closest(anchor)) return;
      if (t.closest('.modal-scrim, .menu, .minical, .toast, .popover')) return;
      dismiss.current();
    };
    document.addEventListener('pointerdown', down, true);
    return () => document.removeEventListener('pointerdown', down, true);
  }, [anchor]);

  return (
    <motion.aside
      ref={ref}
      className={`popover side-${pos?.side ?? 'none'}`}
      style={{ left: pos?.left ?? -9999, top: pos?.top ?? 0, visibility: pos ? 'visible' : 'hidden' }}
      initial={{ opacity: 0, scale: 0.97 }}
      animate={{ opacity: 1, scale: 1 }}
      exit={{ opacity: 0, scale: 0.97 }}
      transition={{ type: 'spring', stiffness: 600, damping: 40 }}
      onClick={(e) => e.stopPropagation()}
    >
      {children}
    </motion.aside>
  );
}
