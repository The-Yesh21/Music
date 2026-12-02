import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadUploads } from '../src/api/peacefulUploads.js';
import { recommendSongs, songKey, updateTaste } from '../src/taste.js';

const seed = { Title: 'First', Artist: 'A, B', Category: 'Happy', Genre: 'Jazz' };
const unrelated = { Title: 'Second', Artist: 'C', Category: 'Lonely', Genre: 'Pop' };
const related = { Title: 'Third', Artist: 'B', Category: 'Happy', Genre: 'Jazz' };
const songs = [seed, unrelated, related];

test('new listeners see different moods and listening changes their recommendations', () => {
  assert.deepEqual(recommendSongs([seed, related, unrelated], {}, 2), [seed, unrelated]);
  const taste = updateTaste({}, seed, 'play');
  assert.equal(taste[songKey(seed)].plays, 1);
  assert.deepEqual(recommendSongs(songs, taste, 2), [related, unrelated]);
});

test('a like personalizes picks and removing it restores the cold start', () => {
  const liked = updateTaste({}, seed, 'like');
  assert.equal(recommendSongs(songs, liked, 1)[0], related);
  assert.deepEqual(updateTaste(liked, seed, 'like'), {});
});

test('loads live continuation pages on native and keeps each exact video once', async t => {
  const item = { id: 'abcdefghijk', title: 'First work' };
  const next = { id: '01234567890', title: 'Second work' };
  const request = t.mock.method(globalThis, 'fetch', async () =>
    Response.json({ items: [item, next, next], nextCursor: 'more' }));
  const result = await loadUploads({ videos: [item], cursor: 'p+1', bundled: null },
    { native: true, signal: new AbortController().signal });
  assert.equal(request.mock.calls[0].arguments[0], 'https://music-53zs.vercel.app/api/peaceful-music?cursor=p%2B1');
  assert.deepEqual(result.videos, [item, next]);
  assert.equal(result.cursor, 'more');
});

test('a mid-list outage preserves live uploads and paginates the bundled catalog to its end', async t => {
  const items = Array.from({ length: 54 }, (_, i) => ({ id: String(i).padStart(11, '0'), title: 'Work ' + i }));
  t.mock.method(globalThis, 'fetch', async url =>
    url === '/peaceful_music.json' ? Response.json({ items }) : new Response('', { status: 503 }));
  const options = { native: false, signal: new AbortController().signal };
  const page = await loadUploads({ videos: [items[2]], cursor: 'next', bundled: null }, options);
  assert.equal(page.videos.length, 51);
  assert.ok(page.hasMore);
  const last = await loadUploads(page, options);
  assert.equal(last.hasMore, false);
  assert.equal(new Set(last.videos.map(video => video.id)).size, items.length);
  assert.equal(last.videos[0], items[2]);
});
