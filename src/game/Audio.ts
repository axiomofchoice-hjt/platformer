// All sounds are synthesized with WebAudio, so the game ships without audio
// assets: the graph is built on demand at the moment a sound plays.

const MASTER_VOLUME = 0.42;
const STORAGE_KEY = 'platformer:muted';

interface ToneParams {
  type?: OscillatorType;
  from: number;
  to?: number;
  /** Seconds after "now". */
  at?: number;
  duration: number;
  peak?: number;
  attack?: number;
  lowpass?: number;
}

type AudioContextConstructor = typeof AudioContext;

function getAudioContextConstructor(): AudioContextConstructor | null {
  const scope = window as unknown as {
    AudioContext?: AudioContextConstructor;
    webkitAudioContext?: AudioContextConstructor;
  };
  return scope.AudioContext ?? scope.webkitAudioContext ?? null;
}

function readStoredMute(): boolean {
  try {
    return window.localStorage.getItem(STORAGE_KEY) === '1';
  } catch {
    return false;
  }
}

export class Audio {
  private context: AudioContext | null = null;
  private master: GainNode | null = null;
  private noise: AudioBuffer | null = null;
  private muted = readStoredMute();

  get isMuted(): boolean {
    return this.muted;
  }

  /**
   * Must run inside a user gesture: browsers only let the audio context start
   * after a tap or key press.
   */
  unlock(): void {
    const context = this.ensureContext();
    if (!context) return;
    if (context.state !== 'running') {
      void context.resume().catch(() => undefined);
    }
  }

  setMuted(muted: boolean): void {
    this.muted = muted;
    try {
      window.localStorage.setItem(STORAGE_KEY, muted ? '1' : '0');
    } catch {
      // Private mode can refuse storage; the setting still applies this run.
    }
    const context = this.context;
    const master = this.master;
    if (!context || !master) return;
    const now = context.currentTime;
    master.gain.cancelScheduledValues(now);
    master.gain.setTargetAtTime(muted ? 0 : MASTER_VOLUME, now, 0.04);
  }

  toggleMuted(): boolean {
    this.setMuted(!this.muted);
    return this.muted;
  }

  jump(): void {
    this.tone({ type: 'triangle', from: 300, to: 660, duration: 0.16, peak: 0.3, lowpass: 2600 });
  }

  doubleJump(): void {
    this.tone({ type: 'triangle', from: 430, to: 980, duration: 0.18, peak: 0.26, lowpass: 3400 });
    this.tone({ type: 'sine', from: 1320, to: 1980, at: 0.03, duration: 0.22, peak: 0.08 });
  }

  land(speed: number): void {
    const strength = Math.min(1, Math.max(0, (speed - 4) / 16));
    this.tone({
      type: 'sine',
      from: 155,
      to: 54,
      duration: 0.13 + strength * 0.04,
      peak: 0.26 + strength * 0.12,
    });
    this.noiseBurst(0, 0.09 + strength * 0.05, 0.1 + strength * 0.13, 900, 220);
  }

  /** 风车叶片扫中玩家：一记风声加一记闷响。 */
  bladeHit(): void {
    this.noiseBurst(0, 0.24, 0.2, 5200, 380);
    this.tone({ type: 'triangle', from: 210, to: 72, duration: 0.2, peak: 0.22, lowpass: 1100 });
    this.tone({ type: 'sine', from: 1180, to: 520, at: 0.012, duration: 0.14, peak: 0.07 });
  }

  /** 碎平台开始抖动：石头内部裂开的低哑声。 */
  crumbleCrack(): void {
    this.noiseBurst(0, 0.18, 0.075, 1800, 520);
    this.tone({ type: 'triangle', from: 138, to: 74, duration: 0.2, peak: 0.11, lowpass: 780 });
    this.tone({ type: 'square', from: 92, to: 61, at: 0.05, duration: 0.16, peak: 0.035, lowpass: 420 });
  }

  /** 碎平台整块塌下去：一记闷响加碎石摩擦。 */
  crumbleFall(): void {
    this.noiseBurst(0, 0.5, 0.16, 900, 140);
    this.tone({ type: 'sine', from: 152, to: 42, duration: 0.42, peak: 0.24, lowpass: 520 });
    this.tone({ type: 'triangle', from: 240, to: 96, at: 0.09, duration: 0.2, peak: 0.06, lowpass: 900 });
  }

  checkpoint(): void {
    const notes = [880, 1108.73, 1318.51];
    notes.forEach((frequency, index) => {
      const at = index * 0.075;
      this.tone({ type: 'sine', from: frequency, at, duration: 0.85, peak: 0.16, attack: 0.006 });
      this.tone({
        type: 'triangle',
        from: frequency * 2,
        at,
        duration: 0.45,
        peak: 0.045,
        attack: 0.006,
      });
    });
  }

  victory(): void {
    const notes = [523.25, 659.25, 783.99, 1046.5];
    const starts = [0, 0.12, 0.24, 0.38];
    notes.forEach((frequency, index) => {
      const at = starts[index];
      const duration = index === notes.length - 1 ? 1.5 : 0.42;
      this.tone({ type: 'triangle', from: frequency, at, duration, peak: 0.22 });
      this.tone({ type: 'sine', from: frequency / 2, at, duration, peak: 0.08 });
      if (index === notes.length - 1) {
        this.tone({ type: 'sine', from: 783.99, at, duration, peak: 0.07 });
        this.tone({ type: 'sine', from: 659.25, at, duration: 1.2, peak: 0.05 });
      }
    });
  }

  private ensureContext(): AudioContext | null {
    if (this.context) return this.context;
    const Constructor = getAudioContextConstructor();
    if (!Constructor) return null;

    let context: AudioContext;
    try {
      context = new Constructor();
    } catch {
      return null;
    }

    const master = context.createGain();
    master.gain.value = this.muted ? 0 : MASTER_VOLUME;

    // Keeps the victory chord from clipping when it lands on top of other sounds.
    const limiter = context.createDynamicsCompressor();
    limiter.threshold.value = -10;
    limiter.knee.value = 6;
    limiter.ratio.value = 6;
    limiter.attack.value = 0.003;
    limiter.release.value = 0.22;

    master.connect(limiter);
    limiter.connect(context.destination);

    this.context = context;
    this.master = master;
    return context;
  }

  private tone(params: ToneParams): void {
    const context = this.context;
    const master = this.master;
    if (!context || !master || this.muted) return;

    const now = context.currentTime + (params.at ?? 0);
    const duration = Math.max(0.02, params.duration);
    const peak = params.peak ?? 0.25;
    const attack = Math.min(params.attack ?? 0.012, duration * 0.5);

    const oscillator = context.createOscillator();
    oscillator.type = params.type ?? 'sine';
    oscillator.frequency.setValueAtTime(params.from, now);
    if (params.to !== undefined && params.to !== params.from) {
      oscillator.frequency.exponentialRampToValueAtTime(Math.max(20, params.to), now + duration);
    }

    const gain = context.createGain();
    gain.gain.setValueAtTime(0.0001, now);
    gain.gain.exponentialRampToValueAtTime(peak, now + attack);
    gain.gain.exponentialRampToValueAtTime(0.0001, now + duration);

    let output: AudioNode = oscillator;
    if (params.lowpass) {
      const filter = context.createBiquadFilter();
      filter.type = 'lowpass';
      filter.frequency.setValueAtTime(params.lowpass, now);
      oscillator.connect(filter);
      output = filter;
    }

    output.connect(gain);
    gain.connect(master);
    oscillator.start(now);
    oscillator.stop(now + duration + 0.05);
  }

  private noiseBurst(
    at: number,
    duration: number,
    peak: number,
    lowpassFrom: number,
    lowpassTo: number,
  ): void {
    const context = this.context;
    const master = this.master;
    if (!context || !master || this.muted) return;

    const now = context.currentTime + at;
    const source = context.createBufferSource();
    source.buffer = this.noiseBuffer(context);

    const filter = context.createBiquadFilter();
    filter.type = 'lowpass';
    filter.frequency.setValueAtTime(lowpassFrom, now);
    filter.frequency.exponentialRampToValueAtTime(Math.max(60, lowpassTo), now + duration);

    const gain = context.createGain();
    gain.gain.setValueAtTime(0.0001, now);
    gain.gain.exponentialRampToValueAtTime(peak, now + 0.008);
    gain.gain.exponentialRampToValueAtTime(0.0001, now + duration);

    source.connect(filter);
    filter.connect(gain);
    gain.connect(master);
    source.start(now, Math.random() * 0.2, duration + 0.05);
  }

  private noiseBuffer(context: AudioContext): AudioBuffer {
    if (this.noise) return this.noise;
    const length = Math.ceil(context.sampleRate * 0.6);
    const buffer = context.createBuffer(1, length, context.sampleRate);
    const data = buffer.getChannelData(0);
    for (let i = 0; i < length; i += 1) {
      data[i] = Math.random() * 2 - 1;
    }
    this.noise = buffer;
    return buffer;
  }
}
