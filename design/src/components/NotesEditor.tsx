import { useEffect, useRef, useState } from 'react';
import { EditorContent, useEditor, useEditorState, type Editor } from '@tiptap/react';
import { BubbleMenu } from '@tiptap/react/menus';
import StarterKit from '@tiptap/starter-kit';
import { TaskItem, TaskList } from '@tiptap/extension-list';
import { Placeholder } from '@tiptap/extensions';
import { Markdown } from '@tiptap/markdown';
import { Bold, Code, Heading2, Italic, Link2, List, ListChecks, ListOrdered, Quote, Strikethrough } from 'lucide-react';

/**
 * Notes as live rich text, saved as Markdown. Type Markdown and it formats as you go:
 * **bold**, *italic*, ~~strike~~, `code`, "# " heading, "- " list, "1. " numbered,
 * "[ ] " checklist, "> " quote. Select text for a small toolbar; Cmd+B / Cmd+I / Cmd+K work too.
 */
export function NotesEditor({ value, onChange, placeholder = 'Notes, tips, who\'s in...', autoFocus, editable = true, label = 'Notes' }: {
  value: string;
  onChange: (md: string) => void;
  placeholder?: string;
  autoFocus?: boolean;
  editable?: boolean;
  label?: string;
}) {
  const sent = useRef(value);
  const [linking, setLinking] = useState(false);
  const change = useRef(onChange);
  change.current = onChange;

  const editor = useEditor({
    extensions: [
      StarterKit.configure({
        heading: { levels: [1, 2, 3] },
        link: { openOnClick: false, autolink: true, linkOnPaste: true, defaultProtocol: 'https', HTMLAttributes: { rel: 'noopener noreferrer nofollow', target: '_blank' } },
      }),
      TaskList,
      TaskItem.configure({ nested: true }),
      Placeholder.configure({ placeholder }),
      Markdown,
    ],
    content: value,
    contentType: 'markdown',
    editable,
    autofocus: autoFocus ? 'end' : false,
    immediatelyRender: true,
    shouldRerenderOnTransaction: false,
    editorProps: {
      attributes: { class: 'md-editor', 'aria-label': label, role: 'textbox', 'aria-multiline': 'true' },
      handleKeyDown: (_view, e) => {
        if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
          e.preventDefault();
          setLinking(true);
          return true;
        }
        return false;
      },
    },
    onUpdate: ({ editor }) => {
      const md = editor.isEmpty ? '' : editor.getMarkdown().replace(/\s+$/, '');
      if (md === sent.current) return;
      sent.current = md;
      change.current(md);
    },
  });

  // Someone else changed the notes (another device, undo): take theirs, unless you're typing here.
  useEffect(() => {
    if (!editor || value === sent.current) return;
    if (editor.isFocused) return;
    sent.current = value;
    editor.commands.setContent(value, { contentType: 'markdown', emitUpdate: false });
  }, [editor, value]);
  useEffect(() => {
    editor?.setEditable(editable);
  }, [editor, editable]);

  if (!editor) return null;
  return (
    <div className="md-wrap">
      {editable && <Toolbar editor={editor} linking={linking} setLinking={setLinking} />}
      <EditorContent editor={editor} />
    </div>
  );
}

/** Appears over a selection: the usual marks, a link, a heading and lists. */
function Toolbar({ editor, linking, setLinking }: { editor: Editor; linking: boolean; setLinking: (b: boolean) => void }) {
  const [href, setHref] = useState('');
  const s = useEditorState({
    editor,
    selector: ({ editor: e }) => ({
      bold: e.isActive('bold'),
      italic: e.isActive('italic'),
      strike: e.isActive('strike'),
      code: e.isActive('code'),
      link: e.isActive('link'),
      h: e.isActive('heading', { level: 2 }),
      ul: e.isActive('bulletList'),
      ol: e.isActive('orderedList'),
      task: e.isActive('taskList'),
      quote: e.isActive('blockquote'),
    }),
  });
  useEffect(() => {
    if (linking) setHref((editor.getAttributes('link').href as string | undefined) ?? '');
  }, [linking, editor]);
  const link = () => {
    if (editor.isActive('link')) return editor.chain().focus().unsetLink().run();
    setLinking(true);
  };
  const applyLink = () => {
    let url = href.trim();
    setLinking(false);
    if (!url) return editor.chain().focus().extendMarkRange('link').unsetLink().run();
    if (!/^[a-z][a-z0-9+.-]*:/i.test(url)) url = `https://${url}`;
    if (!/^(https?|mailto|tel):/i.test(url)) return; // no javascript: or other odd schemes
    editor.chain().focus().extendMarkRange('link').setLink({ href: url }).run();
  };
  const btn = (on: boolean, label: string, run: () => void, Icon: typeof Bold) => (
    <button type="button" className={on ? 'on' : ''} aria-label={label} title={label} aria-pressed={on} onMouseDown={(e) => e.preventDefault()} onClick={run}>
      <Icon size="0.9rem" strokeWidth={2.2} />
    </button>
  );
  return (
    <BubbleMenu editor={editor} className="md-toolbar" options={{ placement: 'top', offset: 8 }}>
      {linking ? (
        <form
          className="md-link"
          onSubmit={(e) => {
            e.preventDefault();
            applyLink();
          }}
        >
          <Link2 size="0.85rem" />
          <input
            autoFocus
            value={href}
            onChange={(e) => setHref(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Escape') {
                e.preventDefault();
                e.stopPropagation();
                setLinking(false);
                editor.commands.focus();
              }
            }}
            placeholder="Paste or type a link"
            aria-label="Link address"
          />
          <button type="submit">Apply</button>
        </form>
      ) : (
      <>
      {btn(s.bold, 'Bold (Cmd+B)', () => editor.chain().focus().toggleBold().run(), Bold)}
      {btn(s.italic, 'Italic (Cmd+I)', () => editor.chain().focus().toggleItalic().run(), Italic)}
      {btn(s.strike, 'Strikethrough', () => editor.chain().focus().toggleStrike().run(), Strikethrough)}
      {btn(s.code, 'Code', () => editor.chain().focus().toggleCode().run(), Code)}
      {btn(s.link, s.link ? 'Remove link' : 'Link (Cmd+K)', link, Link2)}
      <span className="md-sep" />
      {btn(s.h, 'Heading', () => editor.chain().focus().toggleHeading({ level: 2 }).run(), Heading2)}
      {btn(s.ul, 'Bulleted list', () => editor.chain().focus().toggleBulletList().run(), List)}
      {btn(s.ol, 'Numbered list', () => editor.chain().focus().toggleOrderedList().run(), ListOrdered)}
      {btn(s.task, 'Checklist', () => editor.chain().focus().toggleTaskList().run(), ListChecks)}
      {btn(s.quote, 'Quote', () => editor.chain().focus().toggleBlockquote().run(), Quote)}
      </>
      )}
    </BubbleMenu>
  );
}
