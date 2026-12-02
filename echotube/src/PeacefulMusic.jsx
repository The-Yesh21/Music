import { useCallback, useEffect, useRef, useState } from 'react';
import { isNative } from './nativeAudioBridge';
import { CHANNEL_UPLOADS_URL, loadUploads } from './api/peacefulUploads';

const firstPage = { videos: [], cursor: null, bundled: null, hasMore: true };

export default function PeacefulMusic({ selected, onSelect, onOpenYouTube }) {
  const [page, setPage] = useState(firstPage);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(false);
  const request = useRef(null);

  const load = useCallback(async (previous) => {
    if (request.current && !request.current.signal.aborted) return;
    const controller = new AbortController();
    request.current = controller;
    setLoading(true);
    setError(false);
    try {
      const result = await loadUploads(previous, { native: isNative, signal: controller.signal });
      if (!controller.signal.aborted) setPage(result);
    } catch {
      if (!controller.signal.aborted) setError(true);
    } finally {
      if (!controller.signal.aborted) {
        setLoading(false);
        request.current = null;
      }
    }
  }, []);

  useEffect(() => {
    load(firstPage);
    return () => request.current?.abort();
  }, [load]);

  return (
    <section aria-labelledby="peaceful-title" className="peaceful-music">
      <div className="section-header">
        <h2 id="peaceful-title">Peaceful Music</h2>
        <a href={CHANNEL_UPLOADS_URL} target="_blank" rel="noreferrer" onClick={onOpenYouTube}>Essential Classics ↗</a>
      </div>
      <div className="song-list">
        {page.videos.map(video => (
          <div className="peaceful-upload" key={video.id}>
            <button type="button" className="song-row search-result-row" onClick={() => onSelect(video.id)} aria-expanded={selected === video.id}>
              <img loading="lazy" alt="" src={video.thumbnail || `https://i.ytimg.com/vi/${video.id}/mqdefault.jpg`} />
              <span>{video.title}</span>
            </button>
            {selected === video.id && (
              <div className="peaceful-player">
                <iframe title={video.title} src={`https://www.youtube.com/embed/${video.id}?autoplay=1&playsinline=1`}
                  allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowFullScreen
                  referrerPolicy="strict-origin-when-cross-origin" />
                <a href={`https://www.youtube.com/watch?v=${video.id}`} rel="noreferrer" target="_blank" onClick={onOpenYouTube}>Watch on YouTube ↗</a>
                <button type="button" onClick={() => onSelect(null)}>Close player</button>
              </div>
            )}
          </div>
        ))}
      </div>
      <div className="catalog-footer" aria-live="polite">
        {loading && <p>Loading uploads…</p>}
        {error && <p>Couldn't load these uploads.</p>}
        {!error && !loading && !page.videos.length && <p>No public uploads are available.</p>}
        {!loading && (error || page.hasMore) && (
          <button type="button" className="install-banner-btn" onClick={() => load(page)}>{error ? 'Retry' : 'Load more uploads'}</button>
        )}
      </div>
    </section>
  );
}
