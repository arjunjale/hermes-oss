import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    strictPort: true,
    // The desktop app's browser pane kept serving stale modules after edits; never cache in dev.
    headers: { 'Cache-Control': 'no-store' },
    // With a local server running (see README), the app talks to it; otherwise it runs the offline demo.
    proxy: {
      '/api': { target: 'http://127.0.0.1:8100', changeOrigin: false },
      '/admin/api': { target: 'http://127.0.0.1:8101', changeOrigin: false },
    },
  },
  // Two pages: the trip app (index.html, trips.example.com) and the admin site
  // (admin.html, served only by the admin listener at admin.trips.example.com).
  build: {
    rollupOptions: { input: { app: 'index.html', admin: 'admin.html' } },
    // Current browsers only. Older targets make the CSS minifier rewrite light-dark() into a
    // prefers-color-scheme fallback, which ignores the in-app theme and mixed light and dark.
    cssTarget: ['chrome123', 'edge123', 'firefox120', 'safari17.5'],
  },
});
