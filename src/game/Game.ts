import * as THREE from 'three';
import { Audio } from './Audio';
import { CameraRig } from './CameraRig';
import { Effects } from './Effects';
import { Input } from './Input';
import { PLAYER_HEIGHT, PLAYER_RADIUS, Player } from './Player';
import { World } from './World';
import type { WindmillHit } from './Windmill';
import type { CrumbleEvent } from './Crumble';
import { LEVELS } from './levels';

type Phase = 'menu' | 'playing' | 'paused' | 'victory';

interface UiElements {
  joystick: HTMLElement;
  joystickKnob: HTMLElement;
  jumpButton: HTMLButtonElement;
  pauseButton: HTMLButtonElement;
  soundButton: HTMLButtonElement;
  menuSoundButton: HTMLButtonElement;
  startButton: HTMLButtonElement;
  fullscreenButton: HTMLButtonElement;
  resumeButton: HTMLButtonElement;
  restartButton: HTMLButtonElement;
  replayButton: HTMLButtonElement;
  rotateButton: HTMLButtonElement;
  levelLabel: HTMLElement;
  pauseLevel: HTMLElement;
  checkpointCount: HTMLElement;
  checkpointTotal: HTMLElement;
  timer: HTMLElement;
  resultTime: HTMLElement;
  resultFalls: HTMLElement;
  resultTimeLabel: HTMLElement;
  resultFallsLabel: HTMLElement;
  victoryEyebrow: HTMLElement;
  victoryTitle: HTMLElement;
  victoryCopy: HTMLElement;
  nextLevelButton: HTMLButtonElement;
  nextLevelLabel: HTMLElement;
  replayLabel: HTMLElement;
  pauseTime: HTMLElement;
  pauseCheckpoint: HTMLElement;
  pauseCheckpointTotal: HTMLElement;
  pauseFalls: HTMLElement;
  lockStatus: HTMLElement;
  lockStatusText: HTMLElement;
  dragHint: HTMLElement;
  toast: HTMLElement;
  screenFlash: HTMLElement;
}

function getElement<T extends HTMLElement>(id: string): T {
  const element = document.getElementById(id);
  if (!element) {
    throw new Error(`Missing required element #${id}`);
  }
  return element as T;
}

function formatTime(seconds: number): string {
  const total = Math.max(0, Math.floor(seconds));
  const minutes = Math.floor(total / 60);
  const remainder = total % 60;
  return `${String(minutes).padStart(2, '0')}:${String(remainder).padStart(2, '0')}`;
}

// Browsers refuse to re-lock the pointer right after the user presses Esc,
// so re-locking is delayed until that cooldown has passed.
const POINTER_LOCK_COOLDOWN_MS = 1200;
const POINTER_LOCK_SETTLE_MS = 140;
const POINTER_LOCK_COOLDOWN_MARGIN_MS = 80;
const POINTER_LOCK_STATUS_DELAY_MS = 180;
const ESCAPE_DUPLICATE_GUARD_MS = 50;
// 刚通关的瞬间还在连按 A 的话，别让同一次连按直接跳过结算面板。
const GAMEPAD_VICTORY_GUARD_MS = 600;

export class Game {
  private readonly canvas: HTMLCanvasElement;
  private readonly renderer: THREE.WebGLRenderer;
  private readonly scene = new THREE.Scene();
  private readonly camera: THREE.PerspectiveCamera;
  private readonly world: World;
  private readonly player: Player;
  private readonly input: Input;
  private readonly effects: Effects;
  private readonly cameraRig: CameraRig;
  private readonly audio = new Audio();
  private readonly ui: UiElements;
  private lastFrameTime = 0;

  private readonly axis = new THREE.Vector2();
  private readonly cameraDelta = new THREE.Vector2();
  private readonly moveDirection = new THREE.Vector3();
  private readonly forward = new THREE.Vector3();
  private readonly right = new THREE.Vector3();
  private readonly zeroDirection = new THREE.Vector3();
  private readonly previousPlayerPosition = new THREE.Vector3();

  private phase: Phase = 'menu';
  private elapsed = 0;
  private levelIndex = 0;
  private playTime = 0;
  private totalTime = 0;
  private totalFalls = 0;
  private crumbleHintShown = false;
  private lastCheckpoint = -1;
  private fallCount = 0;
  private lastTimerSecond = -1;
  private isPortrait = false;
  private goalReached = false;
  private gamepadMode = false;
  private victoryShownAt = 0;
  private toastTimer = 0;
  private hintTimer = 0;
  private resizeTimer = 0;
  private bladeCooldown = 0;
  private updraftHintShown = false;

  private readonly isMobile =
    window.matchMedia('(pointer: coarse)').matches || navigator.maxTouchPoints > 0;

  // Desktop-only mouse look: touch-capable devices keep the joystick instead.
  private readonly isDesktop =
    !this.isMobile && window.matchMedia('(hover: hover) and (pointer: fine)').matches;
  private pointerLockFailed = false;
  private pointerLockPauseAt = 0;
  private pointerLockReadyAt = 0;
  private pointerLockTimer = 0;
  private pointerLockPending = false;
  private pointerLockAttempting = false;
  private lockStatusTimer = 0;

  constructor(canvas: HTMLCanvasElement) {
    this.canvas = canvas;
    document.body.classList.toggle('is-desktop', this.isDesktop);

    this.ui = {
      joystick: getElement('joystick'),
      joystickKnob: getElement('joystick-knob'),
      jumpButton: getElement('jump-button'),
      pauseButton: getElement('pause-button'),
      soundButton: getElement('sound-button'),
      menuSoundButton: getElement('menu-sound-button'),
      startButton: getElement('start-button'),
      fullscreenButton: getElement('fullscreen-button'),
      resumeButton: getElement('resume-button'),
      restartButton: getElement('restart-button'),
      replayButton: getElement('replay-button'),
      rotateButton: getElement('rotate-button'),
      levelLabel: getElement('level-label'),
      pauseLevel: getElement('pause-level'),
      checkpointCount: getElement('checkpoint-count'),
      checkpointTotal: getElement('checkpoint-total'),
      timer: getElement('timer'),
      resultTime: getElement('result-time'),
      resultFalls: getElement('result-falls'),
      resultTimeLabel: getElement('result-time-label'),
      resultFallsLabel: getElement('result-falls-label'),
      victoryEyebrow: getElement('victory-eyebrow'),
      victoryTitle: getElement('victory-title'),
      victoryCopy: getElement('victory-copy'),
      nextLevelButton: getElement('next-level-button'),
      nextLevelLabel: getElement('next-level-label'),
      replayLabel: getElement('replay-label'),
      pauseTime: getElement('pause-time'),
      pauseCheckpoint: getElement('pause-checkpoint'),
      pauseCheckpointTotal: getElement('pause-checkpoint-total'),
      pauseFalls: getElement('pause-falls'),
      lockStatus: getElement('lock-status'),
      lockStatusText: getElement('lock-status-text'),
      dragHint: getElement('drag-hint'),
      toast: getElement('toast'),
      screenFlash: getElement('screen-flash'),
    };

    this.renderer = new THREE.WebGLRenderer({
      canvas,
      antialias: true,
      alpha: false,
      powerPreference: 'high-performance',
    });
    this.renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.08;
    const lowQuality = new URLSearchParams(window.location.search).has('low');
    this.renderer.shadowMap.enabled = !lowQuality;
    this.renderer.shadowMap.type = THREE.PCFShadowMap;

    this.camera = new THREE.PerspectiveCamera(60, 1, 0.1, 420);
    this.world = new World(this.scene);
    this.player = new Player();
    this.player.teleport(this.world.spawnPoint, Math.PI);
    this.scene.add(this.player.root);
    this.effects = new Effects(this.scene);
    this.input = new Input(canvas, this.ui.joystick, this.ui.joystickKnob, this.ui.jumpButton);
    this.cameraRig = new CameraRig(this.camera);

    this.scene.updateMatrixWorld(true);
    this.cameraRig.reset(this.player.position, this.world.cameraOcclusion, 0.1);
    this.resize();

    document.body.dataset.phase = 'menu';
    this.ui.checkpointCount.textContent = '0';
    this.ui.timer.textContent = '00:00';
    this.applyLevelUi();
    this.updateSoundButton();

    this.bindEvents();
    this.handleViewportChange();
    this.updateFullscreenButton();
    this.setupDesktopNote();

    this.lastFrameTime = performance.now();
    if (import.meta.env.DEV) {
      const debugWindow = window as Window & {
        __platformer?: {
          state: () => Record<string, unknown>;
          teleport: (x: number, y: number, z: number) => void;
          gotoLevel: (index: number) => void;
        };
      };
      debugWindow.__platformer = {
        state: () => ({
          phase: this.phase,
          level: this.levelIndex,
          levelName: LEVELS[this.levelIndex].name,
          brokenPlatforms: this.world.crumblePlatforms.filter((platform) => platform.isBroken)
            .length,
          solids: this.world.solids.length,
          levelObjects: this.world.group.children.length,
          drawCalls: this.renderer.info.render.calls,
          camera: this.camera.position.toArray().map((value) => Math.round(value * 10) / 10),
          cameraDistance: this.camera.position.distanceTo(this.player.position),
          fadedOccluders: this.world.cameraOcclusion.fadedCount,
          portrait: this.isPortrait,
          desktop: this.isDesktop,
          pointerLocked: document.pointerLockElement === this.canvas,
          yaw: this.cameraRig.yawAngle,
          position: this.player.position.toArray(),
          velocity: this.player.velocity.toArray(),
          grounded: this.player.isGrounded,
          checkpoint: this.lastCheckpoint,
          falls: this.fallCount,
          playTime: this.playTime,
        }),
        teleport: (x: number, y: number, z: number) => {
          this.player.teleport(new THREE.Vector3(x, y, z), Math.PI);
          this.scene.updateMatrixWorld(true);
          this.cameraRig.reset(this.player.position, this.world.cameraOcclusion, 0.08);
        },
        gotoLevel: (index: number) => {
          this.startLevel(index);
        },
      };
    }
    requestAnimationFrame(this.animate);
  }

  private bindEvents(): void {
    this.ui.startButton.addEventListener('click', () => {
      void this.enterImmersive();
      this.startRun();
    });
    this.ui.fullscreenButton.addEventListener('click', () => {
      void this.enterFullscreenOnly();
    });
    this.ui.pauseButton.addEventListener('click', () => this.pauseGame());
    const toggleSound = (): void => {
      this.audio.unlock();
      this.audio.toggleMuted();
      this.updateSoundButton();
    };
    this.ui.soundButton.addEventListener('click', toggleSound);
    this.ui.menuSoundButton.addEventListener('click', toggleSound);
    this.ui.resumeButton.addEventListener('click', () => this.resumeGame());
    this.ui.restartButton.addEventListener('click', () => {
      this.startLevel(this.levelIndex);
    });
    this.ui.replayButton.addEventListener('click', () => {
      void this.enterImmersive();
      this.startRun();
    });
    this.ui.nextLevelButton.addEventListener('click', () => {
      this.startLevel(this.levelIndex + 1);
    });
    this.ui.rotateButton.addEventListener('click', () => {
      void this.enterImmersive();
    });

    // If the first lock request was refused, a click on the world can retry it.
    this.canvas.addEventListener('pointerdown', () => {
      if (
        this.phase === 'playing' &&
        this.isDesktop &&
        document.pointerLockElement !== this.canvas
      ) {
        this.schedulePointerLock();
      }
    });

    // 手柄按键不算浏览器的「用户手势」：用手柄开始游戏时音频可能仍被挂起，
    // 第一次点屏幕时补一次解锁。
    document.addEventListener('pointerdown', () => this.audio.unlock(), { once: true });

    window.addEventListener('resize', () => {
      window.clearTimeout(this.resizeTimer);
      this.resizeTimer = window.setTimeout(() => {
        this.resize();
        this.handleViewportChange();
      }, 120);
    });

    window.addEventListener('orientationchange', () => {
      window.clearTimeout(this.resizeTimer);
      this.resizeTimer = window.setTimeout(() => {
        this.resize();
        this.handleViewportChange();
      }, 220);
    });

    if (screen.orientation) {
      screen.orientation.addEventListener('change', () => {
        window.setTimeout(() => this.handleViewportChange(), 120);
      });
    }

    document.addEventListener('fullscreenchange', () => {
      this.updateFullscreenButton();
      window.setTimeout(() => {
        this.resize();
        this.handleViewportChange();
      }, 120);
    });

    document.addEventListener('visibilitychange', () => {
      if (document.hidden && this.phase === 'playing') {
        this.pauseGame();
      }
    });

    // Pointer lock swallows the Esc keydown, so losing the lock is the pause trigger.
    document.addEventListener('pointerlockchange', this.onPointerLockChange);
    document.addEventListener('pointerlockerror', this.onPointerLockError);

    window.addEventListener('keydown', (event) => {
      if (event.code === 'KeyM' && !event.repeat) {
        event.preventDefault();
        toggleSound();
        return;
      }

      if (event.code !== 'Escape' || event.repeat) return;

      if (this.phase === 'playing') {
        event.preventDefault();
        this.pauseGame();
        return;
      }

      if (this.phase !== 'paused') return;

      // Chrome suppresses the Esc that exits pointer lock, but other browsers
      // may still deliver it just after pointerlockchange; ignore only that
      // duplicate, not a deliberate second press.
      if (performance.now() - this.pointerLockPauseAt < ESCAPE_DUPLICATE_GUARD_MS) return;

      event.preventDefault();
      this.resumeGame();
    });
  }

  private setupDesktopNote(): void {
    this.updateStartFootnote();
    this.updateDragHintText();
  }

  private updateStartFootnote(): void {
    const note = document.querySelector<HTMLElement>('.start-footnote');
    if (!note) return;

    if (this.input.isGamepadConnected) {
      note.textContent = '手柄已连接 · 左摇杆移动 · A 跳跃 · 右摇杆转视角 · Start 暂停';
      return;
    }
    if (!this.isDesktop) {
      note.textContent = '建议横屏游玩 · 两座浮岛 · 旗子即检查点';
      return;
    }
    note.textContent = this.supportsPointerLock
      ? 'WASD 移动 · 空格跳跃 · 移动鼠标转视角 · M 静音 · Esc 暂停 / 继续'
      : 'WASD 移动 · 空格跳跃 · 按住鼠标拖动转视角 · M 静音 · Esc 暂停 / 继续';
  }

  /** 手柄现身/断开时切换界面：收起触屏控件，提示改成手柄操作。 */
  private syncGamepadMode(): void {
    const connected = this.input.isGamepadConnected;
    if (connected === this.gamepadMode) return;
    this.gamepadMode = connected;

    document.body.classList.toggle('is-gamepad', connected);
    this.updateStartFootnote();
    this.updateDragHintText();

    if (connected) {
      if (this.isDesktop) {
        // 手柄玩家不需要锁定鼠标，也别再弹「等待鼠标锁定」。
        window.clearTimeout(this.pointerLockTimer);
        this.pointerLockTimer = 0;
        this.pointerLockPending = false;
        this.pointerLockAttempting = false;
      }
      if (this.phase === 'playing') {
        this.showToast('手柄已连接 · 左摇杆移动 · A 跳跃 · 右摇杆转视角');
      }
    }

    this.updateLockStatus();
  }

  /** A 在游戏里跳跃；在菜单、暂停和结算界面里当确认键，Start 负责暂停/继续。 */
  private handleGamepadMenuInput(): void {
    const confirm = this.input.takeGamepadConfirm();
    const start = this.input.takeGamepadStart();
    if (this.isPortrait) return;

    if (this.phase === 'playing') {
      if (start) this.pauseGame();
      return;
    }

    if (!confirm && !start) return;

    if (this.phase === 'menu') {
      void this.enterImmersive();
      this.startRun();
    } else if (this.phase === 'paused') {
      this.resumeGame();
    } else if (this.phase === 'victory') {
      if (performance.now() - this.victoryShownAt < GAMEPAD_VICTORY_GUARD_MS) return;
      if (this.levelIndex >= LEVELS.length - 1) {
        void this.enterImmersive();
        this.startRun();
      } else {
        this.startLevel(this.levelIndex + 1);
      }
    }
  }

  private animate = (): void => {
    requestAnimationFrame(this.animate);
    const now = performance.now();
    const rawDelta = Math.min((now - this.lastFrameTime) / 1000, 1);
    this.lastFrameTime = now;
    const delta = Math.min(rawDelta, 0.05);
    this.elapsed += delta;

    this.input.update(delta);
    this.syncGamepadMode();
    this.handleGamepadMenuInput();

    const crumbleEvents = this.world.update(
      delta,
      this.elapsed,
      this.player.position,
      this.player.isGrounded,
      this.phase === 'playing' && !this.isPortrait,
    );
    this.handleCrumbleEvents(crumbleEvents);
    this.effects.update(delta);

    if (this.phase === 'playing' && !this.isPortrait) {
      this.updatePlaying(delta, rawDelta);
    } else if (this.phase === 'menu' || this.phase === 'victory') {
      this.player.update(
        delta,
        this.zeroDirection,
        false,
        false,
        this.world.solids,
        this.world.island,
      );
    }

    const cameraDelta = this.input.takeCameraDelta(this.cameraDelta);
    this.cameraRig.update(delta, this.player.position, cameraDelta, this.world.cameraOcclusion);
    this.renderer.render(this.scene, this.camera);
  };

  private updatePlaying(delta: number, rawDelta: number): void {
    this.previousPlayerPosition.copy(this.player.position);
    this.bladeCooldown = Math.max(0, this.bladeCooldown - delta);

    this.input.getAxis(this.axis);
    const yaw = this.cameraRig.yawAngle;
    this.forward.set(-Math.sin(yaw), 0, -Math.cos(yaw));
    this.right.set(Math.cos(yaw), 0, -Math.sin(yaw));

    this.moveDirection
      .set(0, 0, 0)
      .addScaledVector(this.forward, this.axis.y)
      .addScaledVector(this.right, this.axis.x);

    if (this.moveDirection.lengthSq() > 1) {
      this.moveDirection.normalize();
    }

    const result = this.player.update(
      delta,
      this.moveDirection,
      this.input.takeJump(),
      this.input.isJumpHeld,
      this.world.solids,
      this.world.island,
    );

    this.applyUpdrafts();

    if (this.bladeCooldown <= 0) {
      this.checkWindmillHit();
    }

    if (result.jumped) {
      this.effects.jumpDust(this.player.position);
      this.audio.jump();
    }
    if (result.doubleJumped) {
      this.effects.jumpDust(this.player.position, true);
      this.audio.doubleJump();
    }
    if (result.landed) {
      if (result.landingSpeed > 1.5) {
        this.audio.land(result.landingSpeed);
      }
      if (result.landingSpeed > 3) {
        this.effects.landingDust(this.player.position, result.landingSpeed);
      }
    }
    if (result.footstep) {
      this.effects.runDust(this.player.position);
    }

    const checkpoint = this.world.tryActivateCheckpoint(
      this.player.position,
      this.player.isGrounded,
    );
    if (checkpoint >= 0) {
      this.lastCheckpoint = checkpoint;
      this.ui.checkpointCount.textContent = String(checkpoint + 1);
      const flag = this.world.checkpoints[checkpoint];
      this.effects.checkpointBurst(flag.position);
      this.audio.checkpoint();
      if (checkpoint + 1 === this.world.totalCheckpoints) {
        this.showToast('检查点已点亮 · 云门就在前面');
      } else {
        this.showToast(`检查点 ${checkpoint + 1} / ${this.world.totalCheckpoints} 已点亮`);
      }
    }

    if (result.fell) {
      this.handleFall();
      return;
    }

    this.playTime += rawDelta;
    const currentSecond = Math.floor(this.playTime);
    if (currentSecond !== this.lastTimerSecond) {
      this.lastTimerSecond = currentSecond;
      this.ui.timer.textContent = formatTime(this.playTime);
    }

    if (!this.goalReached) {
      const dx = this.player.position.x - this.world.goalPosition.x;
      const dz = this.player.position.z - this.world.goalPosition.z;
      const dy = this.player.position.y - this.world.goalPosition.y;
      if (dx * dx + dz * dz < 1.9 * 1.9 && dy > -0.4 && dy < 2.0) {
        this.winGame();
      }
    }
  }

  private startRun(): void {
    this.totalTime = 0;
    this.totalFalls = 0;
    this.startLevel(0);
  }

  /** 载入指定关卡并开始跑；计时和跌落按关重置，累计值只在整轮开始时清零。 */
  private startLevel(index: number): void {
    this.audio.unlock();
    this.levelIndex = Math.max(0, Math.min(index, LEVELS.length - 1));
    const level = LEVELS[this.levelIndex];
    this.world.loadLevel(level);
    this.goalReached = false;
    this.bladeCooldown = 0;
    this.playTime = 0;
    this.lastTimerSecond = -1;
    this.lastCheckpoint = -1;
    this.fallCount = 0;
    this.updraftHintShown = false;
    this.crumbleHintShown = false;
    this.ui.checkpointCount.textContent = '0';
    this.ui.timer.textContent = '00:00';
    this.ui.resultTime.textContent = '00:00';
    this.ui.resultFalls.textContent = '0';
    this.ui.toast.classList.remove('is-visible');
    window.clearTimeout(this.hintTimer);

    this.effects.clear();
    this.input.clear();
    this.player.teleport(this.world.spawnPoint, Math.PI);
    this.scene.updateMatrixWorld(true);
    this.cameraRig.reset(this.player.position, this.world.cameraOcclusion, 0.08);
    this.applyLevelUi();
    this.setPhase('playing');
    this.schedulePointerLock();
    this.showDragHint();
    const hint = level.hint;
    if (hint) {
      window.setTimeout(() => {
        if (this.phase === 'playing') this.showToast(hint);
      }, 700);
    }
  }

  private applyLevelUi(): void {
    const level = LEVELS[this.levelIndex];
    this.ui.levelLabel.textContent = `第 ${this.levelIndex + 1} 关`;
    this.ui.pauseLevel.textContent = `${level.name} · 第 ${this.levelIndex + 1} / ${LEVELS.length} 关`;
    this.ui.checkpointTotal.textContent = `/ ${this.world.totalCheckpoints}`;
    this.ui.pauseCheckpointTotal.textContent = `/ ${this.world.totalCheckpoints}`;
  }

  private handleCrumbleEvents(events: readonly CrumbleEvent[]): void {
    for (const event of events) {
      if (event.type === 'warning') {
        this.audio.crumbleCrack();
        if (!this.crumbleHintShown) {
          this.crumbleHintShown = true;
          this.showToast('石块松了 · 别停，快跳走');
        }
      } else if (event.type === 'fell') {
        this.audio.crumbleFall();
        this.effects.crumbleDust(event.platform.center);
      }
    }
  }

  private applyUpdrafts(): void {
    for (const updraft of this.world.updrafts) {
      if (!updraft.contains(this.player.position)) continue;
      this.player.applyUpdraft(updraft.liftSpeed);
      if (!this.updraftHintShown) {
        this.updraftHintShown = true;
        this.showToast('上升气流 · 人会被往上托');
      }
      return;
    }
  }

  private checkWindmillHit(): void {
    for (const windmill of this.world.windmills) {
      const hit = windmill.hitTest(
        this.player.position,
        this.previousPlayerPosition,
        PLAYER_RADIUS,
        PLAYER_HEIGHT,
      );
      if (!hit) continue;
      this.handleWindmillHit(hit);
      return;
    }
  }

  private handleWindmillHit(hit: WindmillHit): void {
    const airborne = !this.player.isGrounded;
    // 空中挨一下会被扇得更远，跳着硬闯多半会掉下去；地面上会被推回近侧重新找时机。
    this.player.knockback(
      hit.push,
      airborne ? 6.6 : 3.4,
      airborne ? 3.4 : 1.9,
      airborne ? 0.32 : 0.45,
    );
    this.effects.bladeImpact(hit.point);
    this.audio.bladeHit();
    this.cameraRig.kick(airborne ? 0.62 : 0.4);
    this.bladeCooldown = 0.7;
    this.showToast(
      airborne ? '被扇叶扇回来了 · 等叶片让开空档再跳' : '扇叶扫过来了 · 看准空档再穿过去',
    );
  }

  private pauseGame(): void {
    if (this.phase !== 'playing') return;
    this.updatePauseStats();
    this.setPhase('paused');
    this.input.clear();
  }

  private resumeGame(): void {
    if (this.phase !== 'paused') return;
    this.setPhase('playing');
    this.schedulePointerLock(POINTER_LOCK_SETTLE_MS);
    this.showDragHint();
  }

  private winGame(): void {
    if (this.goalReached) return;
    this.goalReached = true;
    this.victoryShownAt = performance.now();
    this.totalTime += this.playTime;
    this.totalFalls += this.fallCount;
    this.effects.victoryBurst(this.world.goalPosition);
    this.audio.unlock();
    this.audio.victory();
    this.updateVictoryUi();
    this.setPhase('victory');
  }

  private updateVictoryUi(): void {
    const final = this.levelIndex >= LEVELS.length - 1;
    const level = LEVELS[this.levelIndex];
    this.ui.resultTimeLabel.textContent = final ? '总用时' : '本关用时';
    this.ui.resultFallsLabel.textContent = final ? '总跌落' : '本关跌落';
    this.ui.resultTime.textContent = formatTime(final ? this.totalTime : this.playTime);
    this.ui.resultFalls.textContent = String(final ? this.totalFalls : this.fallCount);
    this.ui.victoryEyebrow.textContent = final ? 'ALL GATES CLEARED' : 'GATE CLEARED';
    this.ui.victoryTitle.textContent = final ? '群岛的尽头' : '云门已开启';
    this.ui.victoryCopy.textContent = final
      ? `${LEVELS.length} 座岛都走完了，合计用时 ${formatTime(this.totalTime)}、跌落 ${this.totalFalls} 次。`
      : `第 ${this.levelIndex + 1} 关「${level.name}」通过，下一关：${LEVELS[this.levelIndex + 1].name}。`;
    this.ui.nextLevelButton.hidden = final;
    if (!final) {
      this.ui.nextLevelLabel.textContent = `进入第 ${this.levelIndex + 2} 关 · ${LEVELS[this.levelIndex + 1].name}`;
    }
    this.ui.replayLabel.textContent = final ? '再玩一次' : '重玩本关';
    this.ui.replayButton.classList.toggle('primary-button', final);
    this.ui.replayButton.classList.toggle('ghost-button', !final);
  }

  private handleFall(): void {
    this.input.clear();
    this.effects.clear();
    this.flashScreen();
    this.fallCount += 1;

    const checkpoint =
      this.lastCheckpoint >= 0 ? this.world.checkpoints[this.lastCheckpoint] : null;
    this.player.teleport(checkpoint ? checkpoint.respawn : this.world.spawnPoint, Math.PI);
    this.scene.updateMatrixWorld(true);
    this.cameraRig.reset(this.player.position, this.world.cameraOcclusion, 0.08);
    this.showToast(
      checkpoint
        ? `掉出云海 · 回到检查点 ${this.lastCheckpoint + 1} / ${this.world.totalCheckpoints}`
        : '掉出云海 · 已回到起点',
    );
  }

  private updatePauseStats(): void {
    this.ui.pauseTime.textContent = formatTime(this.playTime);
    this.ui.pauseCheckpoint.textContent = String(this.lastCheckpoint + 1);
    this.ui.pauseFalls.textContent = String(this.fallCount);
  }

  private get supportsPointerLock(): boolean {
    return typeof this.canvas.requestPointerLock === 'function';
  }

  private requestPointerLock(): void {
    if (!this.isDesktop || !this.supportsPointerLock) return;
    if (document.pointerLockElement === this.canvas) return;

    try {
      const result = this.canvas.requestPointerLock() as unknown;
      if (result instanceof Promise) {
        void result.catch(() => this.onPointerLockError());
      }
    } catch {
      this.onPointerLockError();
    }
  }

  private releasePointerLock(): void {
    if (document.pointerLockElement === this.canvas) {
      this.pointerLockReadyAt = performance.now() + POINTER_LOCK_COOLDOWN_MS;
      document.exitPointerLock();
    }
  }

  private schedulePointerLock(minDelay = 0): void {
    if (!this.isDesktop || !this.supportsPointerLock) return;
    if (this.input.isGamepadConnected) {
      this.updateLockStatus();
      return;
    }

    window.clearTimeout(this.pointerLockTimer);
    this.pointerLockTimer = 0;

    const cooldownRemaining = Math.max(0, this.pointerLockReadyAt - performance.now());
    const wait = Math.max(
      minDelay,
      cooldownRemaining > 0 ? cooldownRemaining + POINTER_LOCK_COOLDOWN_MARGIN_MS : 0,
    );

    this.pointerLockAttempting = true;
    this.pointerLockPending = wait > 250;
    this.pointerLockTimer = window.setTimeout(() => {
      this.pointerLockTimer = 0;
      this.pointerLockPending = false;
      if (this.phase === 'playing' && !this.isPortrait) {
        this.requestPointerLock();
      } else {
        this.pointerLockAttempting = false;
      }
      this.updateDragHintText();
      this.updateLockStatus();
    }, wait);

    this.updateDragHintText();
    this.updateLockStatus();
  }

  private readonly onPointerLockChange = (): void => {
    const locked = document.pointerLockElement === this.canvas;
    document.body.classList.toggle('is-pointer-locked', locked);

    if (locked) {
      window.clearTimeout(this.pointerLockTimer);
      this.pointerLockTimer = 0;
      this.pointerLockPending = false;
      this.pointerLockFailed = false;
      this.pointerLockAttempting = false;
    } else {
      const now = performance.now();
      this.pointerLockReadyAt = now + POINTER_LOCK_COOLDOWN_MS;
      this.pointerLockAttempting = false;
      if (this.phase === 'playing') {
        this.pointerLockPauseAt = now;
        // Esc releases the lock before the page sees the keydown.
        this.pauseGame();
      }
    }

    this.updateDragHintText();
    this.updateLockStatus();
  };

  private readonly onPointerLockError = (): void => {
    if (!this.isDesktop) return;
    this.pointerLockAttempting = false;
    this.pointerLockFailed = true;
    this.updateDragHintText();
    this.updateLockStatus();
  };

  private updateDragHintText(): void {
    const label = this.ui.dragHint.querySelector<HTMLElement>('span');
    if (!label) return;

    if (this.input.isGamepadConnected) {
      label.textContent = '右摇杆 · 旋转视角 · Start 暂停';
    } else if (!this.isDesktop) {
      label.textContent = '拖动空白处 · 旋转视角';
    } else if (this.pointerLockPending) {
      label.textContent = '可按住拖动临时转视角 · Esc 暂停';
    } else if (this.pointerLockFailed || !this.supportsPointerLock) {
      label.textContent = '按住拖动 · 旋转视角 · Esc 暂停';
    } else {
      label.textContent = '移动鼠标 · 转视角 · Esc 暂停';
    }
  }

  private updateLockStatus(): void {
    if (!this.isDesktop) return;

    const locked = document.pointerLockElement === this.canvas;
    const shouldShow =
      this.phase === 'playing' &&
      !locked &&
      !this.isPortrait &&
      !this.input.isGamepadConnected;

    window.clearTimeout(this.lockStatusTimer);
    this.lockStatusTimer = 0;

    if (!shouldShow) {
      this.ui.lockStatus.classList.remove('is-visible');
      document.body.classList.remove('is-waiting-lock');
      return;
    }

    if (this.pointerLockAttempting) {
      this.ui.lockStatusText.textContent = '等待鼠标锁定…';
    } else if (!this.supportsPointerLock) {
      this.ui.lockStatusText.textContent = '鼠标锁定不可用 · 按住拖动转视角';
    } else if (this.pointerLockFailed) {
      this.ui.lockStatusText.textContent = '鼠标未锁定 · 点击画面重试';
    } else {
      this.ui.lockStatusText.textContent = '等待鼠标锁定…';
    }

    const show = (): void => {
      this.lockStatusTimer = 0;
      if (this.phase === 'playing' && document.pointerLockElement !== this.canvas) {
        this.ui.lockStatus.classList.add('is-visible');
        document.body.classList.add('is-waiting-lock');
      }
    };

    if (this.ui.lockStatus.classList.contains('is-visible')) {
      document.body.classList.add('is-waiting-lock');
      return;
    }

    const delay =
      this.pointerLockFailed || !this.supportsPointerLock
        ? 0
        : POINTER_LOCK_STATUS_DELAY_MS;

    if (delay === 0) {
      show();
    } else {
      this.lockStatusTimer = window.setTimeout(show, delay);
    }
  }

  private setPhase(phase: Phase): void {
    this.phase = phase;
    document.body.dataset.phase = phase;
    this.updateFullscreenButton();
    this.input.setEnabled(phase === 'playing' && !this.isPortrait);
    if (phase !== 'playing') {
      this.ui.dragHint.classList.remove('is-visible');
      this.input.clear();
      window.clearTimeout(this.pointerLockTimer);
      this.pointerLockTimer = 0;
      this.pointerLockPending = false;
      this.pointerLockAttempting = false;
      this.releasePointerLock();
    }
    this.updateLockStatus();
  }

  private showDragHint(): void {
    window.clearTimeout(this.hintTimer);
    this.updateDragHintText();
    this.ui.dragHint.classList.remove('is-visible');
    // Restart the one-shot CSS animation.
    void this.ui.dragHint.offsetWidth;
    this.ui.dragHint.classList.add('is-visible');
    this.hintTimer = window.setTimeout(() => {
      this.ui.dragHint.classList.remove('is-visible');
    }, 5000);
  }

  private showToast(message: string): void {
    window.clearTimeout(this.toastTimer);
    this.ui.toast.textContent = message;
    this.ui.toast.classList.add('is-visible');
    this.toastTimer = window.setTimeout(() => {
      this.ui.toast.classList.remove('is-visible');
    }, 1600);
  }

  private flashScreen(): void {
    this.ui.screenFlash.classList.remove('is-flashing');
    void this.ui.screenFlash.offsetWidth;
    this.ui.screenFlash.classList.add('is-flashing');
  }

  private resize(): void {
    const width = window.innerWidth;
    const height = window.innerHeight;
    this.renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
    this.renderer.setSize(width, height, false);
    this.camera.aspect = width / Math.max(1, height);
    this.camera.updateProjectionMatrix();
  }

  private handleViewportChange(): void {
    const portrait = window.innerHeight > window.innerWidth;
    this.isPortrait = portrait;
    document.body.classList.toggle('portrait', portrait);
    this.input.setEnabled(this.phase === 'playing' && !portrait);
    if (portrait) {
      this.input.clear();
    }
    this.updateFullscreenButton();
    this.updateLockStatus();
  }

  private updateFullscreenButton(): void {
    const supported = typeof document.documentElement.requestFullscreen === 'function';
    const shouldShow =
      supported && !this.isPortrait && !document.fullscreenElement && this.phase === 'menu';
    this.ui.fullscreenButton.hidden = !shouldShow;
  }

  private updateSoundButton(): void {
    const muted = this.audio.isMuted;
    const label = muted ? '开启音效' : '关闭音效';
    for (const button of [this.ui.soundButton, this.ui.menuSoundButton]) {
      button.classList.toggle('is-muted', muted);
      button.setAttribute('aria-pressed', String(muted));
      button.setAttribute('aria-label', label);
      button.title = label;
    }
  }

  private async enterFullscreenOnly(): Promise<void> {
    if (document.fullscreenElement) return;
    try {
      if (typeof document.documentElement.requestFullscreen !== 'function') {
        this.showToast('当前浏览器不支持全屏');
        return;
      }
      await document.documentElement.requestFullscreen({ navigationUI: 'hide' });
    } catch {
      this.showToast('当前浏览器未允许全屏');
      return;
    }

    if (this.isMobile) {
      try {
        const orientation = screen.orientation as ScreenOrientation & {
          lock?: (orientation: 'landscape') => Promise<void>;
        };
        if (orientation?.lock) {
          await orientation.lock('landscape');
        }
      } catch {
        // Orientation locking is optional; the game already works in landscape.
      }
    }

    this.updateFullscreenButton();
    window.setTimeout(() => {
      this.resize();
      this.handleViewportChange();
    }, 180);
  }

  private async enterImmersive(): Promise<void> {
    if (!this.isMobile) return;
    try {
      if (!document.fullscreenElement && document.documentElement.requestFullscreen) {
        await document.documentElement.requestFullscreen({ navigationUI: 'hide' });
      }
    } catch {
      // Fullscreen can be unavailable in embedded browsers; the game still works.
    }
    try {
      const orientation = screen.orientation as ScreenOrientation & {
        lock?: (orientation: 'landscape') => Promise<void>;
      };
      if (orientation?.lock) {
        await orientation.lock('landscape');
      }
    } catch {
      // iOS and some embedded browsers only support manual rotation.
    }
    window.setTimeout(() => {
      this.resize();
      this.handleViewportChange();
    }, 180);
  }
}
