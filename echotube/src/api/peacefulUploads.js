const UPLOADS_API = '/api/peaceful-music';
const BUNDLED_PAGE_SIZE = 50;

export const CHANNEL_UPLOADS_URL = 'https://www.youtube.com/playlist?list=UUohcCsF4Eon2BWj3_QD__YQ';

function validUploads(items) {
  if (!Array.isArray(items)) throw new Error('Invalid uploads response');
  return items.filter(video => video && /^[\w-]{11}$/.test(video.id) && typeof video.title === 'string');
}

export async function loadUploads({ cursor, bundled, videos }, { native, signal }) {
  if (!bundled) {
    const host = native ? 'https://music-53zs.vercel.app' : '';
    const query = cursor ? `?cursor=${encodeURIComponent(cursor)}` : '';
    try {
      const response = await fetch(`${host}${UPLOADS_API}${query}`, { signal });
      if (!response.ok) throw new Error('Uploads unavailable');
      const data = await response.json();
      const items = validUploads(data.items);
      const nextCursor = data.nextCursor || null;
      if (nextCursor && nextCursor === cursor) throw new Error('Invalid uploads cursor');
      const seen = new Set(videos.map(video => video.id));
      const additions = items.filter(video => {
        if (seen.has(video.id)) return false;
        seen.add(video.id);
        return true;
      });
      return { videos: [...videos, ...additions], cursor: nextCursor, hasMore: !!nextCursor, bundled: null };
    } catch (error) {
      if (signal.aborted) throw error;
      // Live API failed, fall through to bundled
      console.warn('Live uploads API failed, falling back to bundled:', error.message);
    }
    try {
      const response = await fetch('/peaceful_music.json', { signal });
      if (!response.ok) throw new Error('Bundled uploads unavailable');
      bundled = validUploads((await response.json()).items);
    } catch (bundledError) {
      if (signal.aborted) throw bundledError;
      // Both live and bundled failed - return error state for caller to handle
      console.error('Both live and bundled uploads failed:', bundledError.message);
      return { videos, cursor: null, hasMore: false, bundled: [], error: bundledError.message };
    }
  }

  // An outage can happen mid-list. Match by video ID because new uploads can
  // shift the live and bundled page boundaries.
  const seen = new Set(videos.map(video => video.id));
  const remaining = bundled.filter(video => !seen.has(video.id));
  return {
    videos: [...videos, ...remaining.slice(0, BUNDLED_PAGE_SIZE)],
    bundled,
    cursor: null,
    hasMore: remaining.length > BUNDLED_PAGE_SIZE,
  };
}