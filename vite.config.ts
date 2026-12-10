import { defineConfig } from 'vite';

export default defineConfig({
  // GitHub Pages 项目站点地址是 /platformer/，本地 dev 与 preview 不受影响。
  base: '/platformer/',
  server: {
    host: '0.0.0.0',
    port: 5173,
  },
  build: {
    target: 'es2020',
    chunkSizeWarningLimit: 700,
  },
});
