import * as THREE from 'three';

const MOVEMENT_CODES = new Set([
  'KeyW',
  'KeyA',
  'KeyS',
  'KeyD',
  'ArrowUp',
  'ArrowDown',
  'ArrowLeft',
  'ArrowRight',
]);

const CAMERA_SENSITIVITY = 0.0048;
const POINTER_LOCK_SENSITIVITY = 0.0024;
const MAX_LOOK_DELTA = 90;

export class Input {
  private readonly keys = new Set<string>();
  private readonly touchAxis = new THREE.Vector2();
  private readonly combinedAxis = new THREE.Vector2();
  private readonly cameraDelta = new THREE.Vector2();
  private enabled = false;

  private jumpQueued = false;
  private keyboardJumpHeld = false;
  private touchJumpHeld = false;

  private joystickPointerId: number | null = null;
  private joystickTravel = 48;

  private cameraPointerId: number | null = null;
  private lastCameraX = 0;
  private lastCameraY = 0;

  private jumpPointerId: number | null = null;

  private readonly joystickElement: HTMLElement;
  private readonly joystickKnob: HTMLElement;
  private readonly jumpButton: HTMLButtonElement;
  private readonly canvas: HTMLCanvasElement;

  private readonly onKeyDown = (event: KeyboardEvent): void => {
    if (MOVEMENT_CODES.has(event.code) || event.code === 'Space') {
      event.preventDefault();
    }
    if (!this.enabled) return;

    if (event.code === 'Space') {
      if (!event.repeat) {
        this.jumpQueued = true;
        this.keyboardJumpHeld = true;
      }
      return;
    }
    if (MOVEMENT_CODES.has(event.code)) {
      this.keys.add(event.code);
    }
  };

  private readonly onKeyUp = (event: KeyboardEvent): void => {
    if (MOVEMENT_CODES.has(event.code) || event.code === 'Space') {
      event.preventDefault();
    }
    this.keys.delete(event.code);
    if (event.code === 'Space') {
      this.keyboardJumpHeld = false;
    }
  };

  private readonly onWindowBlur = (): void => {
    this.clear();
  };

  private readonly onMouseMove = (event: MouseEvent): void => {
    if (!this.enabled || document.pointerLockElement !== this.canvas) return;
    const dx = THREE.MathUtils.clamp(event.movementX, -MAX_LOOK_DELTA, MAX_LOOK_DELTA);
    const dy = THREE.MathUtils.clamp(event.movementY, -MAX_LOOK_DELTA, MAX_LOOK_DELTA);
    this.cameraDelta.x += dx * POINTER_LOCK_SENSITIVITY;
    this.cameraDelta.y += dy * POINTER_LOCK_SENSITIVITY;
  };

  private readonly onCanvasPointerDown = (event: PointerEvent): void => {
    if (!this.enabled) return;
    // In pointer lock the cursor is captured for mouse look; don't start a drag.
    if (document.pointerLockElement === this.canvas) return;
    if (event.pointerType === 'mouse' && event.button !== 0) return;
    if (this.cameraPointerId !== null) return;

    this.cameraPointerId = event.pointerId;
    this.lastCameraX = event.clientX;
    this.lastCameraY = event.clientY;
    this.canvas.setPointerCapture(event.pointerId);
    this.canvas.classList.add('is-dragging');
  };

  private readonly onCanvasPointerMove = (event: PointerEvent): void => {
    if (document.pointerLockElement === this.canvas) return;
    if (event.pointerId !== this.cameraPointerId) return;
    const dx = event.clientX - this.lastCameraX;
    const dy = event.clientY - this.lastCameraY;
    this.lastCameraX = event.clientX;
    this.lastCameraY = event.clientY;

    // Clamp per-event deltas so a stalled frame can't fling the camera.
    const limit = 80;
    this.cameraDelta.x += THREE.MathUtils.clamp(dx, -limit, limit) * CAMERA_SENSITIVITY;
    this.cameraDelta.y += THREE.MathUtils.clamp(dy, -limit, limit) * CAMERA_SENSITIVITY;
  };

  private readonly endCameraDrag = (event: PointerEvent): void => {
    if (event.pointerId !== this.cameraPointerId) return;
    this.cameraPointerId = null;
    this.canvas.classList.remove('is-dragging');
    if (this.canvas.hasPointerCapture(event.pointerId)) {
      this.canvas.releasePointerCapture(event.pointerId);
    }
  };

  private readonly onJoystickDown = (event: PointerEvent): void => {
    if (!this.enabled || this.joystickPointerId !== null) return;
    event.preventDefault();
    this.joystickPointerId = event.pointerId;
    this.joystickElement.setPointerCapture(event.pointerId);
    this.joystickElement.classList.add('active');

    const rect = this.joystickElement.getBoundingClientRect();
    this.joystickTravel = rect.width * 0.32;
    this.updateJoystick(event.clientX, event.clientY);
  };

  private readonly onJoystickMove = (event: PointerEvent): void => {
    if (event.pointerId !== this.joystickPointerId) return;
    event.preventDefault();
    this.updateJoystick(event.clientX, event.clientY);
  };

  private readonly endJoystick = (event: PointerEvent): void => {
    if (event.pointerId !== this.joystickPointerId) return;
    this.joystickPointerId = null;
    this.touchAxis.set(0, 0);
    this.joystickElement.classList.remove('active');
    this.joystickKnob.style.setProperty('--knob-x', '0px');
    this.joystickKnob.style.setProperty('--knob-y', '0px');
    if (this.joystickElement.hasPointerCapture(event.pointerId)) {
      this.joystickElement.releasePointerCapture(event.pointerId);
    }
  };

  private readonly onJumpDown = (event: PointerEvent): void => {
    if (!this.enabled || this.jumpPointerId !== null) return;
    event.preventDefault();
    this.jumpPointerId = event.pointerId;
    this.touchJumpHeld = true;
    this.jumpQueued = true;
    this.jumpButton.classList.add('is-pressed');
    this.jumpButton.setPointerCapture(event.pointerId);
  };

  private readonly endJump = (event: PointerEvent): void => {
    if (event.pointerId !== this.jumpPointerId) return;
    this.jumpPointerId = null;
    this.touchJumpHeld = false;
    this.jumpButton.classList.remove('is-pressed');
    if (this.jumpButton.hasPointerCapture(event.pointerId)) {
      this.jumpButton.releasePointerCapture(event.pointerId);
    }
  };

  constructor(
    canvas: HTMLCanvasElement,
    joystick: HTMLElement,
    joystickKnob: HTMLElement,
    jumpButton: HTMLButtonElement,
  ) {
    this.canvas = canvas;
    this.joystickElement = joystick;
    this.joystickKnob = joystickKnob;
    this.jumpButton = jumpButton;

    window.addEventListener('keydown', this.onKeyDown, { passive: false });
    window.addEventListener('keyup', this.onKeyUp, { passive: false });
    window.addEventListener('blur', this.onWindowBlur);
    document.addEventListener('mousemove', this.onMouseMove);

    canvas.addEventListener('pointerdown', this.onCanvasPointerDown);
    canvas.addEventListener('pointermove', this.onCanvasPointerMove);
    canvas.addEventListener('pointerup', this.endCameraDrag);
    canvas.addEventListener('pointercancel', this.endCameraDrag);
    canvas.addEventListener('contextmenu', (event) => event.preventDefault());

    joystick.addEventListener('pointerdown', this.onJoystickDown);
    joystick.addEventListener('pointermove', this.onJoystickMove);
    joystick.addEventListener('pointerup', this.endJoystick);
    joystick.addEventListener('pointercancel', this.endJoystick);
    joystick.addEventListener('lostpointercapture', () => {
      this.joystickPointerId = null;
      this.touchAxis.set(0, 0);
      this.joystickElement.classList.remove('active');
      this.joystickKnob.style.setProperty('--knob-x', '0px');
      this.joystickKnob.style.setProperty('--knob-y', '0px');
    });

    jumpButton.addEventListener('pointerdown', this.onJumpDown);
    jumpButton.addEventListener('pointerup', this.endJump);
    jumpButton.addEventListener('pointercancel', this.endJump);
    jumpButton.addEventListener('lostpointercapture', () => {
      this.jumpPointerId = null;
      this.touchJumpHeld = false;
      this.jumpButton.classList.remove('is-pressed');
    });
  }

  setEnabled(enabled: boolean): void {
    if (this.enabled === enabled) return;
    this.enabled = enabled;
    if (!enabled) {
      this.clear();
    }
  }

  getAxis(out: THREE.Vector2): THREE.Vector2 {
    let x = this.touchAxis.x;
    let y = this.touchAxis.y;

    if (this.keys.has('KeyD') || this.keys.has('ArrowRight')) x += 1;
    if (this.keys.has('KeyA') || this.keys.has('ArrowLeft')) x -= 1;
    if (this.keys.has('KeyW') || this.keys.has('ArrowUp')) y += 1;
    if (this.keys.has('KeyS') || this.keys.has('ArrowDown')) y -= 1;

    this.combinedAxis.set(x, y);
    if (this.combinedAxis.lengthSq() > 1) {
      this.combinedAxis.normalize();
    }
    return out.copy(this.combinedAxis);
  }

  takeJump(): boolean {
    const queued = this.jumpQueued;
    this.jumpQueued = false;
    return queued;
  }

  get isJumpHeld(): boolean {
    return this.keyboardJumpHeld || this.touchJumpHeld;
  }

  takeCameraDelta(out: THREE.Vector2): THREE.Vector2 {
    out.copy(this.cameraDelta);
    this.cameraDelta.set(0, 0);
    return out;
  }

  clear(): void {
    this.keys.clear();
    this.touchAxis.set(0, 0);
    this.cameraDelta.set(0, 0);
    this.jumpQueued = false;
    this.keyboardJumpHeld = false;
    this.touchJumpHeld = false;
    this.joystickPointerId = null;
    this.cameraPointerId = null;
    this.jumpPointerId = null;
    this.joystickElement.classList.remove('active');
    this.jumpButton.classList.remove('is-pressed');
    this.canvas.classList.remove('is-dragging');
    this.joystickKnob.style.setProperty('--knob-x', '0px');
    this.joystickKnob.style.setProperty('--knob-y', '0px');
  }

  private updateJoystick(clientX: number, clientY: number): void {
    const rect = this.joystickElement.getBoundingClientRect();
    const centerX = rect.left + rect.width / 2;
    const centerY = rect.top + rect.height / 2;
    let dx = clientX - centerX;
    let dy = clientY - centerY;
    const distance = Math.hypot(dx, dy);

    if (distance > this.joystickTravel) {
      const scale = this.joystickTravel / distance;
      dx *= scale;
      dy *= scale;
    }

    this.joystickKnob.style.setProperty('--knob-x', `${dx.toFixed(2)}px`);
    this.joystickKnob.style.setProperty('--knob-y', `${dy.toFixed(2)}px`);

    const rawX = dx / this.joystickTravel;
    const rawY = -dy / this.joystickTravel;
    const magnitude = Math.min(1, Math.hypot(rawX, rawY));
    const deadZone = 0.12;

    if (magnitude <= deadZone) {
      this.touchAxis.set(0, 0);
      return;
    }

    const directionX = rawX / Math.max(magnitude, 0.0001);
    const directionY = rawY / Math.max(magnitude, 0.0001);
    const strength = (magnitude - deadZone) / (1 - deadZone);
    this.touchAxis.set(directionX * strength, directionY * strength);
  }
}
