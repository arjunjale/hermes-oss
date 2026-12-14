// The public page never edits notes (it has none); this stands in for the Tiptap editor so the
// share build doesn't carry it (vite.share.config.ts).
export function NotesEditor(_: Record<string, unknown>) {
  return null;
}
