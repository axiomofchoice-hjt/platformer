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

// Xbox 手柄走浏览器标准的 gamepad mapping：A 是 0，Start/Menu 是 9，
// 左摇杆是 axes[0..1]，右摇杆是 axes[2..3]；摇杆向上、向左都是负数。
const GAMEPAD_BUTTON_A = 0;
const GAMEPAD_BUTTON_START = 9;
const GAMEPAD_MOVE_DEADZONE = 0.16;
const GAMEPAD_LOOK_DEADZONE = 0.18;
// 摇杆中心附近压低响应，方便微调方向；推到底仍是满速。
const GAMEPAD_MOVE_CURVE = 1.25;
const GAMEPAD_LOOK_CURVE = 1.7;
// 右摇杆推到底时的转视角速度（弧度/秒），按帧时长换算，和帧率无关。
const GAMEPAD_LOOK_SPEED_X = 2.6;
const GAMEPAD_LOOK_SPEED_Y = 1.9;

function isGamepadButtonPressed(gamepad: Gamepad, index: number): boolean {
  const button = gamepad.buttons[index];
  return button ? button.pressed || button.value > 0.5 : false;
}

export class Input {
  private readonly keys = new Set<string>();
  private readonly touchAxis = new THREE.Vector2();
  private readonly combinedAxis = new THREE.Vector2();
  private readonly cameraDelta = new THREE.Vector2();
  private enabled = false;

  private jumpQueued = false;
  private keyboardJumpHeld = false;
  private touchJumpHeld = false;

  private gamepadIndex: number | null = null;
  private gamepadConnectedFlag = false;
  private readonly gamepadAxis = new THREE.Vector2();
  private readonly gamepadLook = new THREE.Vector2();
  private gamepadJumpHeld = false;
  private gamepadJumpPrev = false;
  private gamepadStartPrev = false;
  private gamepadConfirmQueued = false;
  private gamepadStartQueued = false;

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

  /**
   * 每帧轮询手柄。浏览器的 Gamepad API 没有摇杆事件，只能主动读取；
   * 菜单里也不停轮询，这样刚连上的手柄（浏览器要求先按一个键）能立刻被认出来。
   */
  update(delta: number): void {
    const gamepad = this.findGamepad();
    const connected = gamepad !== null;

    if (connected !== this.gamepadConnectedFlag) {
      this.gamepadConnectedFlag = connected;
      if (connected) {
        this.resetTouchControls();
      } else {
        this.resetGamepadState();
      }
    }

    if (!gamepad) {
      this.gamepadAxis.set(0, 0);
      return;
    }

    const jumpPressed = isGamepadButtonPressed(gamepad, GAMEPAD_BUTTON_A);
    const startPressed = isGamepadButtonPressed(gamepad, GAMEPAD_BUTTON_START);

    if (jumpPressed && !this.gamepadJumpPrev) {
      // 游戏中 A 是跳跃；菜单、暂停和结算界面上的同一次按键当作「确认」。
      if (this.enabled) {
        this.jumpQueued = true;
      } else {
        this.gamepadConfirmQueued = true;
      }
    }
    if (startPressed && !this.gamepadStartPrev) {
      this.gamepadStartQueued = true;
    }

    this.gamepadJumpPrev = jumpPressed;
    this.gamepadStartPrev = startPressed;
    this.gamepadJumpHeld = this.enabled && jumpPressed;

    if (!this.enabled) {
      this.gamepadAxis.set(0, 0);
      return;
    }

    const axes = gamepad.axes;
    this.readStick(
      axes[0] ?? 0,
      axes[1] ?? 0,
      GAMEPAD_MOVE_DEADZONE,
      GAMEPAD_MOVE_CURVE,
      this.gamepadAxis,
    );
    // 标准 mapping 里左摇杆向上是负值，而游戏里的前进方向是 +y。
    this.gamepadAxis.y = -this.gamepadAxis.y;

    this.readStick(
      axes[2] ?? 0,
      axes[3] ?? 0,
      GAMEPAD_LOOK_DEADZONE,
      GAMEPAD_LOOK_CURVE,
      this.gamepadLook,
    );
    this.cameraDelta.x += this.gamepadLook.x * GAMEPAD_LOOK_SPEED_X * delta;
    this.cameraDelta.y += this.gamepadLook.y * GAMEPAD_LOOK_SPEED_Y * delta;
  }

  get isGamepadConnected(): boolean {
    return this.gamepadConnectedFlag;
  }

  takeGamepadConfirm(): boolean {
    const queued = this.gamepadConfirmQueued;
    this.gamepadConfirmQueued = false;
    return queued;
  }

  takeGamepadStart(): boolean {
    const queued = this.gamepadStartQueued;
    this.gamepadStartQueued = false;
    return queued;
  }

  private findGamepad(): Gamepad | null {
    if (typeof navigator.getGamepads !== 'function') return null;
    const gamepads = navigator.getGamepads();

    const current = this.gamepadIndex !== null ? gamepads[this.gamepadIndex] : null;
    if (current?.connected) return current;

    this.gamepadIndex = null;
    for (let i = 0; i < gamepads.length; i += 1) {
      const gamepad = gamepads[i];
      if (gamepad?.connected) {
        this.gamepadIndex = i;
        return gamepad;
      }
    }
    return null;
  }

  private readStick(
    x: number,
    y: number,
    deadzone: number,
    curve: number,
    out: THREE.Vector2,
  ): void {
    const magnitude = Math.hypot(x, y);
    if (magnitude <= deadzone) {
      out.set(0, 0);
      return;
    }

    // 先把死区外的行程重新映射到 0..1，再按曲线压低中心响应。
    const normalized = Math.min(1, magnitude);
    const strength = Math.pow((normalized - deadzone) / (1 - deadzone), curve);
    const scale = strength / magnitude;
    out.set(x * scale, y * scale);
  }

  private resetGamepadState(): void {
    this.gamepadAxis.set(0, 0);
    this.gamepadLook.set(0, 0);
    this.gamepadJumpHeld = false;
    this.gamepadJumpPrev = false;
    this.gamepadStartPrev = false;
    this.gamepadConfirmQueued = false;
    this.gamepadStartQueued = false;
  }

  /** 手柄接管时清掉触屏摇杆和跳跃键的残留状态（界面上会同时隐藏它们）。 */
  private resetTouchControls(): void {
    if (this.joystickPointerId !== null) {
      if (this.joystickElement.hasPointerCapture(this.joystickPointerId)) {
        this.joystickElement.releasePointerCapture(this.joystickPointerId);
      }
      this.joystickPointerId = null;
    }
    if (this.jumpPointerId !== null) {
      if (this.jumpButton.hasPointerCapture(this.jumpPointerId)) {
        this.jumpButton.releasePointerCapture(this.jumpPointerId);
      }
      this.jumpPointerId = null;
    }

    this.touchAxis.set(0, 0);
    this.touchJumpHeld = false;
    this.joystickElement.classList.remove('active');
    this.jumpButton.classList.remove('is-pressed');
    this.joystickKnob.style.setProperty('--knob-x', '0px');
    this.joystickKnob.style.setProperty('--knob-y', '0px');
  }

  getAxis(out: THREE.Vector2): THREE.Vector2 {
    let x = this.touchAxis.x + this.gamepadAxis.x;
    let y = this.touchAxis.y + this.gamepadAxis.y;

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
    return this.keyboardJumpHeld || this.touchJumpHeld || this.gamepadJumpHeld;
  }

  takeCameraDelta(out: THREE.Vector2): THREE.Vector2 {
    out.copy(this.cameraDelta);
    this.cameraDelta.set(0, 0);
    return out;
  }

  clear(): void {
    this.keys.clear();
    this.touchAxis.set(0, 0);
    this.gamepadAxis.set(0, 0);
    this.cameraDelta.set(0, 0);
    this.jumpQueued = false;
    this.keyboardJumpHeld = false;
    this.touchJumpHeld = false;
    this.gamepadJumpHeld = false;
    this.gamepadConfirmQueued = false;
    this.gamepadStartQueued = false;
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
