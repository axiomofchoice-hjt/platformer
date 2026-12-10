import { defineConfig } from 'vite';

// base 由环境变量 BASE_PATH 决定，默认根路径 /，本地不用管。
// GitHub Pages 项目站点由 .github/workflows/deploy.yml 传入 BASE_PATH=/platformer。
export default defineConfig({
  base: process.env.BASE_PATH ?? '/',
  server: {
    host: '0.0.0.0',
    port: 5173,
  },
  build: {
    target: 'es2020',
    chunkSizeWarningLimit: 700,
  },
});
