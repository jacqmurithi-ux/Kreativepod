import { useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';

type CreatorProfile = {
  creator_id: string;
  slug: string;
  display_name: string;
  bio: string;
};
type Props = { profile: CreatorProfile; onSaved: () => void };

export default function CreatorProfileEditor({ profile, onSaved }: Props) {
  const [displayName, setDisplayName] = useState(profile.display_name);
  const [bio, setBio] = useState(profile.bio ?? '');
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase) return;
    if (!displayName.trim() || displayName.trim().length > 80 || bio.length > 1200) {
      setMessage('Use a display name of 1–80 characters and a bio of at most 1,200 characters.');
      return;
    }
    setBusy(true);
    setMessage('Saving creator profile…');
    const { data, error } = await supabase.from('kp_creators')
      .update({ display_name: displayName.trim(), bio: bio.trim() })
      .eq('id', profile.creator_id)
      .select('id')
      .maybeSingle();
    setBusy(false);
    if (error || !data) {
      setMessage(error?.message ?? 'Profile was not updated. Confirm your active creator membership and profile permissions.');
      return;
    }
    setMessage('Creator profile saved.');
    onSaved();
  }

  return <form className="portal-form creator-profile-editor" onSubmit={save}>
    <h4>Public creator profile</h4>
    <label>Display name<input value={displayName} onChange={event => setDisplayName(event.target.value)} maxLength={80} required /></label>
    <label>About your work<textarea rows={4} value={bio} onChange={event => setBio(event.target.value)} maxLength={1200} /></label>
    <p className="portal-meta">Your public page lives inside the shared marketplace: /creator/{profile.slug}</p>
    <button className="portal-primary" type="submit" disabled={busy}>{busy ? 'Saving…' : 'Save profile'}</button>
    {message && <p className="portal-message" role="status">{message}</p>}
  </form>;
}
