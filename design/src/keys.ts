/** True when a key press belongs to something the person is typing into, or to an open dialog:
 *  app shortcuts must leave it alone. Covers inputs, the rich-text notes editor (contenteditable)
 *  and anything that says it is a text box, checking both the event target and the focused element. */
export function typingIn(e: KeyboardEvent): boolean {
  if (e.isComposing) return true;
  const sel = 'input, textarea, select, [contenteditable]:not([contenteditable="false"]), [role="textbox"], [role="combobox"], [role="listbox"], [role="dialog"]';
  for (const el of [e.target, document.activeElement]) {
    if (el instanceof HTMLElement && (el.isContentEditable || el.closest(sel))) return true;
  }
  return false;
}
