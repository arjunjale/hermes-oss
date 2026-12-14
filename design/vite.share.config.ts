// The public read-only page (share.html → dist-share/share.html): the app in ONE file, every
// script and style inlined, because pages.example.com serves a page as a single document under a CSP
// that allows inline code only. server/share.go fills in the trip.
import { defineConfig, type Plugin } from 'vite';
import react from '@vitejs/plugin-react';

/** Inline the built JS and CSS into share.html and drop the separate files. */
function inlineAll(): Plugin {
  return {
    name: 'hermes-inline-all',
    enforce: 'post',
    generateBundle(_, bundle) {
      const page = bundle['share.html'];
      if (!page || page.type !== 'asset') throw new Error('share.html missing from the bundle');
      let html = String(page.source);
      for (const [name, out] of Object.entries(bundle)) {
        if (name === 'share.html') continue;
        const ref = new RegExp(`<(script|link)[^>]*(src|href)="[^"]*/${name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}"[^>]*>(</script>)?`);
        if (!ref.test(html)) {
          if (out.type === 'chunk') throw new Error(`chunk ${name} isn't referenced from share.html (code splitting must be off)`);
          continue;
        }
        if (out.type === 'chunk') {
          // A literal "</script" inside the code would end the tag early.
          const code = out.code.replace(/<\/(script)/gi, '<\\/$1').replace(/<!--/g, '<\\!--');
          html = html.replace(ref, () => `<script type="module">${code}</script>`);
        } else if (name.endsWith('.css')) {
          const css = String(out.source).replace(/<\/(style)/gi, '<\\/$1');
          html = html.replace(ref, () => `<style>${css}</style>`);
        } else continue;
        delete bundle[name];
      }
      if (/<(script|link)[^>]+(src|href)="\//.test(html)) throw new Error('share.html still loads a file');
      page.source = html;
    },
  };
}

export default defineConfig({
  plugins: [react(), inlineAll()],
  resolve: {
    alias: [
      // What a look-only page never opens: the notes editor (Tiptap) and the PDF export.
      { find: /^\.\/NotesEditor$/, replacement: '/src/share-stubs/NotesEditor.tsx' },
      { find: /^\.\.\/pdf$/, replacement: '/src/share-stubs/pdf.ts' },
    ],
  },
  build: {
    outDir: 'dist-share',
    emptyOutDir: true,
    assetsInlineLimit: () => true,
    cssCodeSplit: false,
    modulePreload: false,
    rollupOptions: { input: { share: 'share.html' }, output: { codeSplitting: false } },
    cssTarget: ['chrome123', 'edge123', 'firefox120', 'safari17.5'],
  },
});
