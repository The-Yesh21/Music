import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';

// Mock the native audio plugin
vi.mock('@mediagrid/capacitor-native-audio', () => ({
  AudioPlayer: {
    create: vi.fn().mockResolvedValue(undefined),
    initialize: vi.fn().mockResolvedValue(undefined),
    play: vi.fn().mockResolvedValue(undefined),
    pause: vi.fn().mockResolvedValue(undefined),
    stop: vi.fn().mockResolvedValue(undefined),
    seek: vi.fn().mockResolvedValue(undefined),
    getCurrentTime: vi.fn().mockResolvedValue({ currentTime: 0 }),
    getDuration: vi.fn().mockResolvedValue({ duration: 0 }),
    destroy: vi.fn().mockResolvedValue(undefined),
    changeAudioSource: vi.fn().mockResolvedValue(undefined),
    changeMetadata: vi.fn().mockResolvedValue(undefined),
    onAudioEnd: vi.fn().mockReturnValue({ remove: vi.fn() }),
    onPlaybackStatusChange: vi.fn().mockReturnValue({ remove: vi.fn() }),
    onAudioReady: vi.fn().mockReturnValue({ remove: vi.fn() }),
  },
}));

describe('nativeAudioBridge', () => {
  let isNative;
  let nativePlay;
  let nativePause;
  let nativeResume;
  let nativeSeek;
  let nativeGetCurrentTime;
  let nativeGetDuration;
  let nativeDestroy;
  let registerNativeEvents;

  beforeEach(async () => {
    vi.resetModules();
    // Mock Capacitor as native
    Object.defineProperty(window, 'Capacitor', {
      value: { isNativePlatform: () => true },
      writable: true,
    });
    const bridge = await import('../src/nativeAudioBridge.js');
    isNative = bridge.isNative;
    nativePlay = bridge.nativePlay;
    nativePause = bridge.nativePause;
    nativeResume = bridge.nativeResume;
    nativeSeek = bridge.nativeSeek;
    nativeGetCurrentTime = bridge.nativeGetCurrentTime;
    nativeGetDuration = bridge.nativeGetDuration;
    nativeDestroy = bridge.nativeDestroy;
    registerNativeEvents = bridge.registerNativeEvents;
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it('detects native platform correctly', () => {
    expect(isNative).toBe(true);
  });

  it('returns false for nativePlay on web', async () => {
    Object.defineProperty(window, 'Capacitor', {
      value: { isNativePlatform: () => false },
      writable: true,
    });
    vi.resetModules();
    const bridge = await import('../src/nativeAudioBridge.js');
    const result = await bridge.nativePlay({ Title: 'Test' }, 'url');
    expect(result).toBe(false);
  });

  it('handles native play/pause/seek cycle', async () => {
    const song = { Title: 'Test Song', Artist: 'Test Artist', Category: 'Happy', image: 'img.jpg' };
    await nativePlay(song, 'https://example.com/stream.mp3');
    await nativePause();
    await nativeResume();
    await nativeSeek(30);
    const time = await nativeGetCurrentTime();
    const duration = await nativeGetDuration();
    expect(typeof time).toBe('number');
    expect(typeof duration).toBe('number');
  });

  it('handles metadata correctly', async () => {
    const song = { Title: 'Test Song', Artist: 'Test Artist', Category: 'Happy', image: 'img.jpg' };
    await nativePlay(song, 'https://example.com/stream.mp3');
    // Verify create was called with correct metadata
    const { AudioPlayer } = await import('@mediagrid/capacitor-native-audio');
    expect(AudioPlayer.create).toHaveBeenCalledWith(
      expect.objectContaining({
        audioId: 'echotube-main',
        audioSource: 'https://example.com/stream.mp3',
        useForNotification: true,
        friendlyTitle: 'Test Song',
        artistName: 'Test Artist',
        albumTitle: 'Happy',
        artworkSource: 'img.jpg',
      })
    );
  });

  it('reuses audioId on subsequent plays', async () => {
    const song = { Title: 'Test Song', Artist: 'Test Artist', Category: 'Happy', image: 'img.jpg' };
    await nativePlay(song, 'https://example.com/stream1.mp3');
    await nativePlay(song, 'https://example.com/stream2.mp3');
    const { AudioPlayer } = await import('@mediagrid/capacitor-native-audio');
    // First call should be create, second should be changeAudioSource
    expect(AudioPlayer.create).toHaveBeenCalledTimes(1);
    expect(AudioPlayer.changeAudioSource).toHaveBeenCalledTimes(1);
  });

  it('registers and unregisters native events', async () => {
    const handlers = {
      onEnded: vi.fn(),
      onPlaying: vi.fn(),
      onPaused: vi.fn(),
    };
    const unsubscribe = await registerNativeEvents(handlers);
    expect(typeof unsubscribe).toBe('function');
    await unsubscribe();
  });
});