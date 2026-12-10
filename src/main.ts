import './style.css';
import { Game } from './game/Game';

const canvas = document.getElementById('game-canvas');

if (!(canvas instanceof HTMLCanvasElement)) {
  throw new Error('Game canvas is missing.');
}

try {
  new Game(canvas);
} catch (error) {
  console.error(error);
  const message = document.createElement('div');
  message.className = 'webgl-error';
  message.innerHTML =
    '<strong>无法启动 3D 场景</strong><span>请使用支持 WebGL 的浏览器，并确认硬件加速已开启。</span>';
  document.body.appendChild(message);
  document.body.dataset.phase = 'error';
}
