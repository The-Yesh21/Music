import { readFile } from 'node:fs/promises';

const UPLOADS_PLAYLIST = 'UUohcCsF4Eon2BWj3_QD__YQ';
const PAGE_SIZE = 50;
const catalogFile = new URL('../public/peaceful_music.json', import.meta.url);

async function bundledPage(offset) {
  const { items } = JSON.parse(await readFile(catalogFile, 'utf8'));
  const end = offset + PAGE_SIZE;
  return {
    items: items.slice(offset, end),
    nextCursor: end < items.length ? `catalog-${end}` : null,
  };
}

async function youtubePage(apiKey, token) {
  const url = new URL('https://www.googleapis.com/youtube/v3/playlistItems');
  url.search = new URLSearchParams({
    part: 'snippet,status', playlistId: UPLOADS_PLAYLIST, maxResults: String(PAGE_SIZE),
    fields: 'nextPageToken,items(status/privacyStatus,snippet(title,resourceId/videoId,thumbnails/medium/url))',
  });
  if (token) url.searchParams.set('pageToken', token);
  const response = await fetch(url, {
    headers: { 'X-Goog-Api-Key': apiKey }, signal: AbortSignal.timeout(4500),
  });
  if (!response.ok) throw new Error('YouTube uploads unavailable');
  const data = await response.json();
  const items = data.items
    .filter(item => item.status?.privacyStatus === 'public' && item.snippet?.resourceId?.videoId)
    .map(({ snippet }) => ({
      id: snippet.resourceId.videoId, title: snippet.title, thumbnail: snippet.thumbnails?.medium?.url,
    }));
  return { items, nextCursor: data.nextPageToken ? `youtube-${data.nextPageToken}` : null };
}

export default async function handler(req, res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, OPTIONS');
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'GET') {
    res.setHeader('Allow', 'GET, OPTIONS');
    return res.status(405).json({ error: 'GET required' });
  }

  const { cursor } = req.query;
  if (cursor !== undefined && (typeof cursor !== 'string' || !/^(?:catalog-\d{1,7}|youtube-[A-Za-z0-9_=-]{1,512})$/.test(cursor))) {
    return res.status(400).json({ error: 'Invalid uploads cursor' });
  }

  const apiKey = process.env.YOUTUBE_API_KEY;
  let page;
  try {
    if (cursor?.startsWith('catalog-')) {
      page = await bundledPage(Number(cursor.slice('catalog-'.length)));
    } else if (apiKey) {
      try {
        page = await youtubePage(apiKey, cursor?.slice('youtube-'.length));
      } catch (error) {
        // Clients can resume from their local catalog by ID after a mid-list outage.
        if (cursor) throw error;
        page = await bundledPage(0);
      }
    } else if (!cursor) {
      page = await bundledPage(0);
    } else {
      return res.status(503).json({ error: 'Live uploads temporarily unavailable' });
    }
  } catch {
    return res.status(503).json({ error: 'Could not load uploads' });
  }
  res.setHeader('Cache-Control', 'public, max-age=300, s-maxage=1800, stale-while-revalidate=3600');
  return res.status(200).json(page);
}
