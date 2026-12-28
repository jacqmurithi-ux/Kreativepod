type CreatorProfile = { id: string; slug: string; display_name: string; bio: string | null; status: string };
type Props = { profile: CreatorProfile; onSaved?: () => void };

export default function CreatorProfileEditor({ profile }: Props) {
  return <section className="portal-form creator-profile-editor" aria-label="Creator profile">
    <h4>Public creator profile</h4>
    <p><strong>{profile.display_name}</strong></p>
    <p>/creator/{profile.slug} · {profile.status}</p>
    <p>{profile.bio || 'No public biography is recorded.'}</p>
    <p className="portal-meta">Profile editing, avatars and cover uploads are disabled until the hosted profile columns, dedicated KREATIVE POD storage bucket and storage policies are verified. This component does not access the club-shop storage buckets.</p>
  </section>;
}
