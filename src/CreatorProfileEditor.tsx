import { useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';

type CreatorProfile = { user_id: string; slug: string; display_name: string; bio: string; avatar_path: string | null; cover_path?: string | null };
type Props = { profile: CreatorProfile; onSaved: () => void };
const BUCKET = 'kp-creator-avatars';
const ALLOWED = ['image/jpeg', 'image/png', 'image/webp', 'image/avif'];

export default function CreatorProfileEditor({ profile, onSaved }: Props) {
  const [displayName, setDisplayName] = useState(profile.display_name);
  const [bio, setBio] = useState(profile.bio);
  const [avatar, setAvatar] = useState<File | null>(null);
  const [cover, setCover] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase) return;
    if (!displayName.trim() || displayName.trim().length > 80 || bio.length > 1200) {
      setMessage('Use a display name of 1–80 characters and a bio of at most 1,200 characters.');
      return;
    }
    if ((avatar && (!ALLOWED.includes(avatar.type) || avatar.size > 2 * 1024 * 1024)) || (cover && (!ALLOWED.includes(cover.type) || cover.size > 2 * 1024 * 1024))) {
      setMessage('Profile image: JPEG, PNG, WebP or AVIF up to 2 MB. Cover image: the same formats up to 2 MB.');
      return;
    }
    setBusy(true); setMessage('Saving profile…');
    let avatarPath = profile.avatar_path;
    let coverPath = profile.cover_path ?? null;
    let uploadedPath: string | null = null;
    let uploadedCoverPath: string | null = null;
    if (cover) {
      const coverExt = cover.type === 'image/jpeg' ? 'jpg' : cover.type.split('/')[1];
      uploadedCoverPath = `${profile.user_id}/cover-${crypto.randomUUID()}.${coverExt}`;
      const { error: coverError } = await supabase.storage.from(BUCKET).upload(uploadedCoverPath, cover, { contentType: cover.type, upsert: false });
      if (coverError) { setBusy(false); setMessage(coverError.message); return; }
      coverPath = uploadedCoverPath;
    }
    if (avatar) {
      const ext = avatar.type === 'image/jpeg' ? 'jpg' : avatar.type.split('/')[1];
      uploadedPath = `${profile.user_id}/${crypto.randomUUID()}.${ext}`;
      const { error: uploadError } = await supabase.storage.from(BUCKET).upload(uploadedPath, avatar, { contentType: avatar.type, upsert: false });
      if (uploadError) {
        if (uploadedCoverPath) await supabase.storage.from(BUCKET).remove([uploadedCoverPath]);
        setBusy(false); setMessage(uploadError.message); return;
      }
      avatarPath = uploadedPath;
    }
    const { data, error } = await supabase.from('creator_profiles')
      .update({ display_name: displayName.trim(), bio: bio.trim(), avatar_path: avatarPath, cover_path: coverPath })
      .eq('user_id', profile.user_id).select('user_id').maybeSingle();
    if (error || !data) {
      if (uploadedPath) await supabase.storage.from(BUCKET).remove([uploadedPath]);
      if (uploadedCoverPath) await supabase.storage.from(BUCKET).remove([uploadedCoverPath]);
      setBusy(false);
      setMessage(error?.message ?? 'Profile was not updated. Confirm that your creator access is active.');
      return;
    }
    if (uploadedPath && profile.avatar_path) await supabase.storage.from(BUCKET).remove([profile.avatar_path]);
    if (uploadedCoverPath && profile.cover_path) await supabase.storage.from(BUCKET).remove([profile.cover_path]);
    setAvatar(null); setCover(null); setBusy(false); setMessage('Public creator profile saved.');
    onSaved();
  }

  async function removeAvatar() {
    if (!supabase || !profile.avatar_path) return;
    setBusy(true); setMessage('Removing profile image…');
    const { data, error } = await supabase.from('creator_profiles').update({ avatar_path: null })
      .eq('user_id', profile.user_id).select('user_id').maybeSingle();
    if (error || !data) { setBusy(false); setMessage(error?.message ?? 'Profile image was not removed.'); return; }
    const { error: storageError } = await supabase.storage.from(BUCKET).remove([profile.avatar_path]);
    setBusy(false); setMessage(storageError ? `Profile updated; old image cleanup needs retry: ${storageError.message}` : 'Profile image removed.');
    onSaved();
  }

  const avatarUrl = profile.avatar_path && supabase
    ? supabase.storage.from(BUCKET).getPublicUrl(profile.avatar_path).data.publicUrl : null;
  const coverUrl = profile.cover_path && supabase
    ? supabase.storage.from(BUCKET).getPublicUrl(profile.cover_path).data.publicUrl : null;

  return <form className="portal-form creator-profile-editor" onSubmit={save}>
    <h4>Public creator profile</h4>
    <div className="creator-avatar-editor">
      {avatarUrl ? <img src={avatarUrl} alt={`${profile.display_name} profile`} /> : <span aria-hidden="true">{profile.display_name.slice(0, 1).toUpperCase()}</span>}
      {coverUrl && <img className="creator-cover-preview" src={coverUrl} alt="Current creator cover" />}
      <label>Profile image<input type="file" accept="image/jpeg,image/png,image/webp,image/avif" onChange={event => setAvatar(event.target.files?.[0] ?? null)} /></label>
      <label>Cover image<input type="file" accept="image/jpeg,image/png,image/webp,image/avif" onChange={event => setCover(event.target.files?.[0] ?? null)} /></label>
      <small>Cover image · JPEG, PNG, WebP or AVIF · max 2 MB</small>
      <small>JPEG, PNG, WebP or AVIF · max 2 MB. Your approved profile image is public.</small>
      {profile.avatar_path && <button className="portal-quiet-button" type="button" onClick={() => void removeAvatar()} disabled={busy}>Remove image</button>}
    </div>
    <label>Display name<input value={displayName} onChange={event => setDisplayName(event.target.value)} maxLength={80} required /></label>
    <label>About your work<textarea rows={4} value={bio} onChange={event => setBio(event.target.value)} maxLength={1200} /></label>
    <p className="portal-meta">Your page lives inside the shared marketplace: /creator/{profile.slug}</p>
    <button className="portal-primary" type="submit" disabled={busy}>{busy ? 'Saving…' : 'Save profile'}</button>
    {message && <p className="portal-message" role="status">{message}</p>}
  </form>;
}
