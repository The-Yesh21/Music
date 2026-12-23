import { useEffect, useState } from 'react';
import { getBestImage, searchSongs } from './api/jiosaavn';
import { songKey } from './taste';

function Artwork({ song }) {
  const [image, setImage] = useState(song.image || null);
  useEffect(() => {
    let cancelled = false;
    if (song.image) return;
    searchSongs(`${song.Title} ${song.Artist}`, 3).then(results => {
      if (!cancelled) setImage(getBestImage(results[0]?.image));
    }).catch(() => {});
    return () => { cancelled = true; };
  }, [song]);
  return <div className="home-artwork">
    {image ? <img src={image} alt="" loading="lazy" /> : <span aria-hidden="true">♪</span>}
  </div>;
}

function Shelf({ title, songs, onPlay, onMore }) {
  if (!songs.length) return null;
  return <section className="home-shelf">
    <div className="section-header"><h2>{title}</h2>{onMore && <button className="text-button" onClick={onMore}>See all</button>}</div>
    <div className="home-card-row">
      {songs.slice(0, 8).map(song => <button key={songKey(song)} className="home-song-card" onClick={() => onPlay(song, songs)}>
        <Artwork song={song} />
        <span className="home-card-title">{song.Title}</span>
        <span className="home-card-artist">{song.Artist || 'Unknown artist'}</span>
      </button>)}
    </div>
  </section>;
}

export default function MusicHome({ songs, recommended, taste, onNavigate, onPlay, onShuffle }) {
  const recent = Object.values(taste).filter(entry => entry.plays > 0)
    .sort((a, b) => (b.lastPlayedAt || 0) - (a.lastPlayedAt || 0));
  const byKey = new Map(songs.map(song => [songKey(song), song]));
  const played = recent.map(song => byKey.get(songKey(song))).filter(Boolean);
  const newest = songs.filter(song => song.isNew || song.isCustom);
  const topRotation = [...recent].sort((a, b) => b.plays - a.plays)
    .map(song => byKey.get(songKey(song))).filter(Boolean);
  const lead = recommended[0];
  return <div className="music-home">
    {lead && <section className="walk-in">
      <div className="walk-in-copy">
        <span className="walk-in-label">Made for your taste</span>
        <h2>Your walk-in mix</h2>
        <p>Music for the way you feel today.</p>
        <button className="primary-action" onClick={() => onPlay(lead, recommended)}>▶ Play mix</button>
        <button className="secondary-action" onClick={() => onShuffle(recommended)}>Shuffle</button>
      </div>
      <div className="walk-in-covers">
        {recommended.slice(0, 3).map(song => <Artwork key={songKey(song)} song={song} />)}
      </div>
    </section>}
    <Shelf title="Recommended For You" songs={recommended} onPlay={onPlay} onMore={() => onNavigate('for-you')} />
    <section className="home-shelf">
      <div className="section-header"><h2>Emotions in your music</h2></div>
      <div className="emotion-grid">
        {[['Happy', 'Feel-good & Sunshine', '☀'], ['Lonely', 'Chill & Solitude', '☾'], ['Enjoyment', 'Euphoria & Hype', 'ϟ']].map(([category, label, icon]) =>
          <button className={`emotion-tile emotion-${category.toLowerCase()}`} key={category} onClick={() => onNavigate('mood', category)}>
            <span aria-hidden="true">{icon}</span><strong>{label}</strong><small>{songs.filter(s => s.Category === category).length} songs</small>
          </button>)}
      </div>
    </section>
    <Shelf title="Newly Added" songs={newest} onPlay={onPlay} />
    <Shelf title="Recently Played" songs={played} onPlay={onPlay} />
    <Shelf title="Top Rotation" songs={topRotation} onPlay={onPlay} />
  </div>;
}
