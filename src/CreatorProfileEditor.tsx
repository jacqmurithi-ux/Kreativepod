import { useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';

type CreatorProfile = {
  creator_id?: string;
  user_id: string;
  slug: string;
  display_name: string;
  bio: string | null;
  avatar_path?: string | null;
  cover_path?: string | null;
};
type Props = { profile: CreatorProfile; onSaved: () => void };

const PROFILE_MEDIA_BUCKET = 'kp-creator-profile-media';
const ACCEPTED_IMAGE_TYPES = ['image/jpeg', 'image/png', 'image/webp', 'image/avif'];
const MAX_IMAGE_BYTES = 2 * 1024 * 1024;

export default function CreatorProfileEditor({ profile, onSaved }: Props) {
  const creatorId = profile.creator_id ?? profile.user_id;
  const [displayName, setDisplayName] = useState(profile.display_name);
  const [bio, setBio] = useState(profile.bio ?? '');
  const [avatarPath, setAvatarPath] = useState(profile.avatar_path ?? null);
  const [coverPath, setCoverPath] = useState(profile.cover_path ?? null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');

  function publicImageUrl(path: string | null) {
    if (!supabase || !path) return '';
    return supabase.storage.from(PROFILE_MEDIA_BUCKET).getPublicUrl(path).data.publicUrl;
  }

  async function saveProfile(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase) return;
    if (!displayName.trim() || displayName.trim().length > 80 || bio.length > 1200) {
      setMessage('Use a display name of 1–80 characters and a bio of at most 1,200 characters.');
      return;
    }
    setBusy(true);
    setMessage('Saving creator profile…');
    const { error } = await supabase.rpc('kp_creator_profile_update', {
      p_creator_id: creatorId,
      p_display_name: displayName.trim(),
      p_bio: bio.trim(),
      p_avatar_path: avatarPath,
      p_cover_path: coverPath,
    });
    setBusy(false);
    if (error) {
      setMessage(error.message);
      return;
    }
    setMessage('Creator profile saved.');
    onSaved();
  }

  async function uploadImage(file: File, kind: 'avatar' | 'cover') {
    if (!supabase) return;
    if (!ACCEPTED_IMAGE_TYPES.includes(file.type) || file.size > MAX_IMAGE_BYTES) {
      setMessage('Use JPEG, PNG, WebP or AVIF up to 2 MB.');
      return;
    }
    const extension = file.type === 'image/jpeg' ? 'jpg' : file.type.split('/')[1];
    const path = `${creatorId}/${kind}-${crypto.randomUUID()}.${extension}`;
    const previousPath = kind === 'avatar' ? avatarPath : coverPath;
    setBusy(true);
    setMessage(`Uploading ${kind === 'avatar' ? 'profile image' : 'cover image'}…`);
    const { error: uploadError } = await supabase.storage
      .from(PROFILE_MEDIA_BUCKET)
      .upload(path, file, { contentType: file.type, upsert: false });
    if (uploadError) {
      setBusy(false);
      setMessage(`Image upload failed: ${uploadError.message}`);
      return;
    }

    const nextAvatarPath = kind === 'avatar' ? path : avatarPath;
    const nextCoverPath = kind === 'cover' ? path : coverPath;
    const { error: saveError } = await supabase.rpc('kp_creator_profile_update', {
      p_creator_id: creatorId,
      p_display_name: displayName.trim(),
      p_bio: bio.trim(),
      p_avatar_path: nextAvatarPath,
      p_cover_path: nextCoverPath,
    });
    if (saveError) {
      const { error: cleanupError } = await supabase.storage.from(PROFILE_MEDIA_BUCKET).remove([path]);
      setBusy(false);
      setMessage(cleanupError
        ? `Profile update failed: ${saveError.message}. The new file also needs cleanup: ${cleanupError.message}.`
        : `Profile update failed: ${saveError.message}. The uploaded file was removed.`);
      return;
    }

    if (kind === 'avatar') setAvatarPath(path);
    else setCoverPath(path);
    if (previousPath && previousPath !== path) {
      const { error: removeError } = await supabase.storage.from(PROFILE_MEDIA_BUCKET).remove([previousPath]);
      if (removeError) setMessage(`Image updated, but the previous file could not be removed: ${removeError.message}`);
      else setMessage(`${kind === 'avatar' ? 'Profile image' : 'Cover image'} updated.`);
    } else {
      setMessage(`${kind === 'avatar' ? 'Profile image' : 'Cover image'} updated.`);
    }
    setBusy(false);
    onSaved();
  }

  return <form className="portal-form creator-profile-editor" onSubmit={saveProfile}>
    <h4>Public creator profile</h4>
    <label>Display name<input value={displayName} onChange={event => setDisplayName(event.target.value)} maxLength={80} required /></label>
    <label>About your work<textarea rows={4} value={bio} onChange={event => setBio(event.target.value)} maxLength={1200} /></label>
    <label>Profile image
      <input type="file" accept="image/jpeg,image/png,image/webp,image/avif" disabled={busy}
        onChange={event => { const file = event.target.files?.[0]; if (file) void uploadImage(file, 'avatar'); event.target.value = ''; }} />
    </label>
    {avatarPath && <img className="creator-profile-image-preview" src={publicImageUrl(avatarPath)} alt="Creator profile" />}
    <label>Cover image
      <input type="file" accept="image/jpeg,image/png,image/webp,image/avif" disabled={busy}
        onChange={event => { const file = event.target.files?.[0]; if (file) void uploadImage(file, 'cover'); event.target.value = ''; }} />
    </label>
    {coverPath && <img className="creator-cover-image-preview" src={publicImageUrl(coverPath)} alt="Creator cover" />}
    <small>JPEG, PNG, WebP or AVIF · max 2 MB per image. Profile images are public on your creator page.</small>
    <p className="portal-meta">Your public page lives inside the shared marketplace: /creator/{profile.slug}</p>
    <button className="portal-primary" type="submit" disabled={busy}>{busy ? 'Saving…' : 'Save profile'}</button>
    {message && <p className="portal-message" role="status">{message}</p>}
  </form>;
}
