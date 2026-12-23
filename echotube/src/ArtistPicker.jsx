import { useEffect, useMemo, useRef, useState } from 'react';
import { artistPortrait } from './api/jiosaavn';

function ArtistPhoto({ name }) {
  const [photo, setPhoto] = useState(null);
  const element = useRef(null);
  useEffect(() => {
    let active = true;
    const load = () => artistPortrait(name).then(url => { if (active) setPhoto(url); }).catch(() => {});
    if (!element.current || typeof IntersectionObserver === 'undefined') {
      load();
      return () => { active = false; };
    }
    const observer = new IntersectionObserver(entries => {
      if (entries.some(entry => entry.isIntersecting)) {
        observer.disconnect();
        load();
      }
    }, { rootMargin: '100px' });
    observer.observe(element.current);
    return () => { active = false; observer.disconnect(); };
  }, [name]);
  return <span ref={element} className="artist-photo">{photo ? <img src={photo} alt="" /> : <span aria-hidden="true">♪</span>}</span>;
}

export default function ArtistPicker({ songs, initial, onSave, onClose }) {
  const [artists, setArtists] = useState(initial.artists || []);
  const [moods, setMoods] = useState(initial.moods || []);
  const [query, setQuery] = useState('');
  const names = useMemo(() => [...new Set([
    ...artists, 'Arijit Singh', 'A.R. Rahman', 'Shreya Ghoshal', 'Anirudh Ravichander', 'Taylor Swift',
    'The Weeknd', 'Coldplay', 'Max Richter', ...songs.flatMap(s => (s.Artist || '').split(',').map(a => a.trim()))
  ])].filter(a => a && a.toLowerCase() !== 'unknown artist'), [songs, artists]);
  const matching = names.filter(name => name.toLowerCase().includes(query.toLowerCase())).slice(0, 36);
  if (query.trim() && !names.some(name => name.toLowerCase() === query.trim().toLowerCase())) matching.unshift(query.trim());
  const toggle = (value, set) => set(previous => previous.includes(value) ? previous.filter(item => item !== value) : [...previous, value]);
  return <div className="artist-picker-backdrop">
    <section className="artist-picker" role="dialog" aria-modal="true" aria-labelledby="artist-picker-title">
      <div className="section-header"><h2 id="artist-picker-title">Who do you love listening to?</h2>{onClose && <button className="text-button" onClick={onClose}>Close</button>}</div>
      <p>Choose your favorite artists and moods.</p>
      <div className="library-filters">
        {[['Happy','Happy'], ['Lonely','Calm / emotional'], ['Enjoyment','Energetic']].map(([mood,label]) =>
          <button key={mood} aria-pressed={moods.includes(mood)} onClick={() => toggle(mood, setMoods)}>{label}</button>)}
      </div>
      <input className="artist-search" type="search" placeholder="Search or enter any artist" aria-label="Search artists" value={query} onChange={event => setQuery(event.target.value)} />
      <div className="artist-picker-grid">
        {matching.map(name => <button key={name} aria-pressed={artists.includes(name)} onClick={() => toggle(name, setArtists)}><ArtistPhoto name={name}/><span>{name}</span></button>)}
      </div>
      <button className="primary-action artist-save" onClick={() => onSave({artists,moods})}>{!artists.length && !moods.length ? 'Skip for now' : `Continue · ${artists.length} selected`}</button>
    </section>
  </div>;
}
