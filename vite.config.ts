import { defineConfig } from 'vite';

// 本地 dev 用根路径 / 方便测试；生产构建走 GitHub Pages 的项目站点路径 /platformer/。
// 想在本地按根路径预览生产构建：BASE_PATH=/ npm run build && npm run preview
export default defineConfig(({ command }) => ({
  base: process.env.BASE_PATH ?? (command === 'build' ? '/platformer/' : '/'),
  server: {
    host: '0.0.0.0',
    port: 5173,
  },
  build: {
    target: 'es2020',
    chunkSizeWarningLimit: 700,
  },
}));
