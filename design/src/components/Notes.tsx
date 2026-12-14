import { Suspense, lazy, type ComponentProps } from 'react';

// The rich editor (Tiptap/ProseMirror) is big; it loads in the background once the page is up,
// and until then the notes show as plain text in the same box.
const load = () => import('./NotesEditor');
const Editor = lazy(() => load().then((m) => ({ default: m.NotesEditor })));

/** Warm the editor up when the browser is idle, so opening a plan never waits for it. */
export function prefetchNotes() {
  const go = () => void load();
  if ('requestIdleCallback' in window) (window as Window & { requestIdleCallback(cb: () => void): number }).requestIdleCallback(go);
  else setTimeout(go, 1500);
}

export function Notes(props: ComponentProps<typeof Editor>) {
  return (
    <Suspense fallback={<div className="md-editor md-fallback">{props.value || <span className="md-ph">{props.placeholder}</span>}</div>}>
      <Editor {...props} />
    </Suspense>
  );
}
