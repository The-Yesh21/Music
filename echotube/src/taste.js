const TASTE_KEY = 'echotube_taste_v1';

export function songKey(song) {
  const title = (song.Title || '').trim().toLowerCase();
  const artist = (song.Artist || '').trim().toLowerCase();
  // Use a unique fallback to prevent collisions when metadata is missing
  const base = title || artist ? `${title}::${artist}` : `unknown::${song.apiId || song.id || Math.random().toString(36).slice(2)}`;
  return base;
}

export function loadTaste() {
  try {
    const entries = JSON.parse(localStorage.getItem(TASTE_KEY));
    if (!Array.isArray(entries)) return {};
    return Object.fromEntries(entries.filter(entry => entry && typeof entry.Title === 'string'
      && Number.isFinite(entry.plays) && entry.plays >= 0).map(entry => [songKey(entry), entry]));
  } catch {
    return {};
  }
}

export function saveTaste(taste) {
  try {
    localStorage.setItem(TASTE_KEY, JSON.stringify(Object.values(taste)));
  } catch {
    // Keep this session's recommendations when device storage is unavailable.
  }
}

export function updateTaste(taste, song, action) {
  const key = songKey(song);
  const previous = taste[key];
  const plays = (previous?.plays || 0) + (action === 'play' ? 1 : 0);
  const liked = action === 'like' ? !previous?.liked : !!previous?.liked;
  const updated = { ...taste };
  if (plays === 0 && !liked) {
    delete updated[key];
  } else {
    const { Title, Artist, Mood, Genre, Category } = song;
    updated[key] = { Title, Artist, Mood, Genre, Category, plays, liked,
      lastPlayedAt: action === 'play' ? Date.now() : previous?.lastPlayedAt };
  }
  return updated;
}

// Keep fields separate so a mood named "Pop" cannot match the genre "Pop".
function features(song) {
  const result = [];
  const add = (field, value, weight) => {
    if (typeof value !== 'string') return;
    const normalized = value.trim().toLowerCase();
    if (normalized && !['unknown', 'unknown artist', 'other'].includes(normalized)) {
      result.push([field + '/' + normalized, weight]);
    }
  };
  for (const artist of new Set((song.Artist || '').split(/,|;|\s+feat\.?\s+/i))) {
    add('artist', artist, 6);
  }
  add('genre', song.Genre, 3);
  add('mood', song.Mood, 2);
  add('category', song.Category, 1);
  return result;
}

export function recommendSongs(songs, taste, limit = 15, preferences = {}) {
  const affinities = new Map();
  for (const artist of preferences.artists || []) affinities.set('artist/' + artist.trim().toLowerCase(), 8);
  for (const mood of preferences.moods || []) affinities.set('category/' + mood.toLowerCase(), 12);
  for (const entry of Object.values(taste)) {
    const strength = Math.log2(1 + entry.plays) + (entry.liked ? 3 : 0);
    for (const [feature] of features(entry)) {
      affinities.set(feature, (affinities.get(feature) || 0) + strength);
    }
  }

  // Interleave moods to give new listeners a starting mix and break equal scores.
  const categoryCounts = new Map();
  const ranked = songs.map(song => {
    const ordinal = categoryCounts.get(song.Category) || 0;
    categoryCounts.set(song.Category, ordinal + 1);
    const score = features(song).reduce((sum, [feature, weight]) =>
      sum + weight * (affinities.get(feature) || 0), 0);
    return { song, score, ordinal, familiar: !!taste[songKey(song)] };
  });
  ranked.sort((a, b) => a.familiar - b.familiar || b.score - a.score || a.ordinal - b.ordinal);
  return ranked.slice(0, limit).map(item => item.song);
}
