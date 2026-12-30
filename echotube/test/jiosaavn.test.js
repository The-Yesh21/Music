import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { getBestImage, getBestStreamUrl, getTrackArtists, mapApiTrackToSong } from '../src/api/jiosaavn.js';

describe('getBestImage', () => {
  it('prefers 500x500 quality', () => {
    const images = [
      { quality: '150x150', url: 'small.jpg' },
      { quality: '500x500', url: 'large.jpg' },
      { quality: '80x80', url: 'tiny.jpg' },
    ];
    expect(getBestImage(images)).toBe('large.jpg');
  });

  it('falls back to 150x150 when 500x500 unavailable', () => {
    const images = [
      { quality: '150x150', url: 'medium.jpg' },
      { quality: '80x80', url: 'tiny.jpg' },
    ];
    expect(getBestImage(images)).toBe('medium.jpg');
  });

  it('falls back to first image when no preferred quality', () => {
    const images = [
      { quality: 'unknown', url: 'first.jpg' },
      { quality: 'also-unknown', url: 'second.jpg' },
    ];
    expect(getBestImage(images)).toBe('first.jpg');
  });

  it('returns null for empty array', () => {
    expect(getBestImage([])).toBeNull();
  });

  it('returns null for null/undefined input', () => {
    expect(getBestImage(null)).toBeNull();
    expect(getBestImage(undefined)).toBeNull();
  });

  it('handles missing url gracefully', () => {
    const images = [
      { quality: '500x500' },
      { quality: '150x150', url: 'valid.jpg' },
    ];
    expect(getBestImage(images)).toBe('valid.jpg');
  });
});

describe('getBestStreamUrl', () => {
  it('prefers 320kbps quality', () => {
    const urls = [
      { quality: '128kbps', url: 'low.mp3' },
      { quality: '320kbps', url: 'high.mp3' },
      { quality: '64kbps', url: 'lowest.mp3' },
    ];
    expect(getBestStreamUrl(urls)).toBe('high.mp3');
  });

  it('falls back to highest available bitrate', () => {
    const urls = [
      { quality: '128kbps', url: 'medium.mp3' },
      { quality: '64kbps', url: 'low.mp3' },
    ];
    expect(getBestStreamUrl(urls)).toBe('medium.mp3');
  });

  it('handles string quality values', () => {
    const urls = [
      { quality: '128kbps', url: 'medium.mp3' },
      { quality: '320kbps', url: 'high.mp3' },
    ];
    expect(getBestStreamUrl(urls)).toBe('high.mp3');
  });

  it('returns null for empty array', () => {
    expect(getBestStreamUrl([])).toBeNull();
  });

  it('returns null for null/undefined input', () => {
    expect(getBestStreamUrl(null)).toBeNull();
    expect(getBestStreamUrl(undefined)).toBeNull();
  });

  it('handles missing url gracefully', () => {
    const urls = [
      { quality: '320kbps' },
      { quality: '128kbps', url: 'valid.mp3' },
    ];
    expect(getBestStreamUrl(urls)).toBe('valid.mp3');
  });
});

describe('getTrackArtists', () => {
  it('uses primary artists array when available', () => {
    const track = {
      artists: { primary: [{ name: 'Artist 1' }, { name: 'Artist 2' }] },
    };
    expect(getTrackArtists(track)).toBe('Artist 1, Artist 2');
  });

  it('falls back to primaryArtists string', () => {
    const track = { primaryArtists: 'Artist 1, Artist 2' };
    expect(getTrackArtists(track)).toBe('Artist 1, Artist 2');
  });

  it('falls back to all artists array', () => {
    const track = { artists: { all: [{ name: 'Artist 1' }, { name: 'Artist 2' }] } };
    expect(getTrackArtists(track)).toBe('Artist 1, Artist 2');
  });

  it('returns Unknown artist when no artist info', () => {
    const track = {};
    expect(getTrackArtists(track)).toBe('Unknown artist');
  });
});

describe('mapApiTrackToSong', () => {
  const mockTrack = {
    id: '12345',
    name: 'Test Song',
    primaryArtists: 'Test Artist',
    image: [{ quality: '500x500', url: 'cover.jpg' }],
    downloadUrl: [{ quality: '320kbps', url: 'stream.mp3' }],
    language: 'Hindi',
  };

  it('maps all required fields', () => {
    const song = mapApiTrackToSong(mockTrack, 'Happy');
    expect(song.Title).toBe('Test Song');
    expect(song.Artist).toBe('Test Artist');
    expect(song.Category).toBe('Happy');
    expect(song.Genre).toBe('Hindi');
    expect(song.image).toBe('cover.jpg');
    expect(song.streamUrl).toBe('stream.mp3');
    expect(song.isNew).toBe(true);
    expect(song.apiId).toBe('12345');
    expect(song.Mood).toBe('');
  });

  it('handles missing optional fields', () => {
    const minimalTrack = { id: '123', name: 'Minimal' };
    const song = mapApiTrackToSong(minimalTrack, 'Lonely');
    expect(song.Title).toBe('Minimal');
    expect(song.Artist).toBe('Unknown artist');
    expect(song.Category).toBe('Lonely');
    expect(song.image).toBeNull();
    expect(song.streamUrl).toBeNull();
    expect(song.apiId).toBe('123');
  });

  it('uses fallback image quality', () => {
    const track = {
      id: '1',
      name: 'Song',
      primaryArtists: 'Artist',
      image: [{ quality: '150x150', url: 'small.jpg' }],
      downloadUrl: [{ quality: '128kbps', url: 'stream.mp3' }],
    };
    const song = mapApiTrackToSong(track, 'Enjoyment');
    expect(song.image).toBe('small.jpg');
  });
});