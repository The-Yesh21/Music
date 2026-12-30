import { describe, it, expect, vi, beforeEach } from 'vitest';
import { songKey, loadTaste, saveTaste, updateTaste, recommendSongs, features } from '../src/taste.js';

describe('songKey', () => {
  it('generates consistent key from title and artist', () => {
    const song = { Title: 'Hello', Artist: 'Adele' };
    expect(songKey(song)).toBe('hello::adele');
  });

  it('handles missing title', () => {
    const song = { Artist: 'Adele' };
    const key = songKey(song);
    expect(key).toContain('unknown::');
    expect(key).not.toBe('::adele');
  });

  it('handles missing artist', () => {
    const song = { Title: 'Hello' };
    const key = songKey(song);
    expect(key).toContain('unknown::');
    expect(key).not.toBe('hello::');
  });

  it('handles missing both title and artist', () => {
    const song = {};
    const key = songKey(song);
    expect(key).toContain('unknown::');
    expect(key).not.toBe('::');
  });

  it('uses apiId as fallback when available', () => {
    const song = { apiId: '12345' };
    const key = songKey(song);
    expect(key).toContain('unknown::');
    expect(key).toContain('12345');
  });

  it('is case insensitive', () => {
    const song1 = { Title: 'HELLO', Artist: 'ADELE' };
    const song2 = { Title: 'hello', Artist: 'adele' };
    expect(songKey(song1)).toBe(songKey(song2));
  });

  it('trims whitespace', () => {
    const song1 = { Title: ' Hello ', Artist: ' Adele ' };
    const song2 = { Title: 'Hello', Artist: 'Adele' };
    expect(songKey(song1)).toBe(songKey(song2));
  });
});

describe('loadTaste', () => {
  beforeEach(() => {
    vi.resetModules();
    localStorage.getItem.mockReturnValue(null);
  });

  it('returns empty object for missing localStorage', () => {
    const taste = loadTaste();
    expect(taste).toEqual({});
  });

  it('returns empty object for invalid JSON', () => {
    localStorage.getItem.mockReturnValue('invalid json');
    const taste = loadTaste();
    expect(taste).toEqual({});
  });

  it('returns empty object for non-array', () => {
    localStorage.getItem.mockReturnValue('{"not": "array"}');
    const taste = loadTaste();
    expect(taste).toEqual({});
  });

  it('filters out invalid entries', () => {
    localStorage.getItem.mockReturnValue(JSON.stringify([
      { Title: 'Valid', Artist: 'Artist', plays: 5, liked: true },
      { Title: 'Invalid', Artist: 'Artist', plays: -1 }, // negative plays
      { plays: 3 }, // missing Title
      null, // null entry
    ]));
    const taste = loadTaste();
    expect(Object.keys(taste)).toHaveLength(1);
    expect(taste['valid::artist']).toBeDefined();
  });
});

describe('updateTaste', () => {
  it('increments plays on play action', () => {
    const taste = {};
    const song = { Title: 'Test', Artist: 'Artist' };
    const updated = updateTaste(taste, song, 'play');
    expect(updated['test::artist'].plays).toBe(1);
  });

  it('toggles liked on like action', () => {
    const taste = { 'test::artist': { Title: 'Test', Artist: 'Artist', plays: 0, liked: false } };
    const song = { Title: 'Test', Artist: 'Artist' };
    let updated = updateTaste(taste, song, 'like');
    expect(updated['test::artist'].liked).toBe(true);
    updated = updateTaste(updated, song, 'like');
    expect(updated['test::artist'].liked).toBe(false);
  });

  it('removes entry when plays=0 and not liked', () => {
    const taste = { 'test::artist': { Title: 'Test', Artist: 'Artist', plays: 0, liked: false } };
    const song = { Title: 'Test', Artist: 'Artist' };
    const updated = updateTaste(taste, song, 'play'); // This adds a play
    // Actually play increments, so let's test with a fresh object
    const taste2 = { 'test::artist': { Title: 'Test', Artist: 'Artist', plays: 0, liked: true } };
    const updated2 = updateTaste(taste2, song, 'like'); // unlikes
    expect(updated2['test::artist']).toBeUndefined();
  });

  it('preserves lastPlayedAt on like action', () => {
    const taste = { 'test::artist': { Title: 'Test', Artist: 'Artist', plays: 5, liked: false, lastPlayedAt: 1000 } };
    const song = { Title: 'Test', Artist: 'Artist' };
    const updated = updateTaste(taste, song, 'like');
    expect(updated['test::artist'].lastPlayedAt).toBe(1000);
  });
});

describe('features', () => {
  it('extracts artist features with correct weight', () => {
    const song = { Artist: 'Arijit Singh, A.R. Rahman' };
    const feats = features(song);
    const artistFeats = feats.filter(([f]) => f.startsWith('artist/'));
    expect(artistFeats).toHaveLength(2);
    artistFeats.forEach(([, weight]) => expect(weight).toBe(6));
  });

  it('extracts genre feature', () => {
    const song = { Genre: 'Bollywood' };
    const feats = features(song);
    expect(feats).toContainEqual(['genre/bollywood', 3]);
  });

  it('extracts mood feature', () => {
    const song = { Mood: 'Romantic' };
    const feats = features(song);
    expect(feats).toContainEqual(['mood/romantic', 2]);
  });

  it('extracts category feature', () => {
    const song = { Category: 'Happy' };
    const feats = features(song);
    expect(feats).toContainEqual(['category/happy', 1]);
  });

  it('filters out unknown values', () => {
    const song = { Artist: 'Unknown Artist', Genre: 'Other', Mood: 'Unknown', Category: 'Happy' };
    const feats = features(song);
    expect(feats.some(([f]) => f.includes('unknown'))).toBe(false);
    expect(feats.some(([f]) => f.includes('other'))).toBe(false);
    expect(feats).toContainEqual(['category/happy', 1]);
  });
});

describe('recommendSongs', () => {
  const mockSongs = [
    { Title: 'Song 1', Artist: 'Artist A', Category: 'Happy', Genre: 'Pop', Mood: 'Upbeat', isNew: false },
    { Title: 'Song 2', Artist: 'Artist B', Category: 'Lonely', Genre: 'Acoustic', Mood: 'Sad', isNew: false },
    { Title: 'Song 3', Artist: 'Artist A', Category: 'Enjoyment', Genre: 'EDM', Mood: 'Energetic', isNew: true },
  ];

  it('returns songs sorted by affinity', () => {
    const taste = {
      'song 1::artist a': { Title: 'Song 1', Artist: 'Artist A', plays: 10, liked: true, Category: 'Happy' },
    };
    const recommendations = recommendSongs(mockSongs, taste, 3, {});
    expect(recommendations[0].Title).toBe('Song 1');
  });

  it('respects artist preferences', () => {
    const taste = {};
    const prefs = { artists: ['Artist B'], moods: [] };
    const recommendations = recommendSongs(mockSongs, taste, 3, prefs);
    expect(recommendations[0].Artist).toBe('Artist B');
  });

  it('respects mood preferences', () => {
    const taste = {};
    const prefs = { artists: [], moods: ['Lonely'] };
    const recommendations = recommendSongs(mockSongs, taste, 3, prefs);
    expect(recommendations[0].Category).toBe('Lonely');
  });

  it('limits results to limit parameter', () => {
    const taste = {};
    const recommendations = recommendSongs(mockSongs, taste, 2, {});
    expect(recommendations).toHaveLength(2);
  });

  it('interleaves categories for variety', () => {
    const manySongs = Array.from({ length: 15 }, (_, i) => ({
      Title: `Song ${i}`,
      Artist: `Artist ${i % 3}`,
      Category: ['Happy', 'Lonely', 'Enjoyment'][i % 3],
      Genre: 'Pop',
      Mood: 'Upbeat',
      isNew: false,
    }));
    const taste = {};
    const recommendations = recommendSongs(manySongs, taste, 15, {});
    // Check that we don't get all same category in a row
    const categories = recommendations.map(s => s.Category);
    let sameInRow = 1;
    for (let i = 1; i < categories.length; i++) {
      if (categories[i] === categories[i-1]) sameInRow++;
      else sameInRow = 1;
      expect(sameInRow).toBeLessThan(5); // Should not have 5 same in a row
    }
  });
});