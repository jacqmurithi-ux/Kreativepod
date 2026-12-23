import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';

type Application = {
  id: string; user_id: string; display_name: string; requested_handle: string;
  about: string; portfolio_url: string | null; status: string; submitted_at: string;
};
type CreatorProfile = { user_id: string; slug: string; display_name: string; bio: string };
type Product = {
  id: string; slug: string; name: string; description: string; product_type: 'physical' | 'digital';
  status: string; currency: string; base_price_minor: number; created_at: string;
};
type CreatorSummary = { user_id: string; slug: string; display_name: string; status: 'active' | 'suspended'; approved_at: string };
type AdminStats = { pending: number; active: number; suspended: number; products: number };

export default function CreatorPortal() {
  const [loading, setLoading] = useState(true);
  const [message, setMessage] = useState('');
  const [userId, setUserId] = useState('');
  const [isAdmin, setIsAdmin] = useState(false);
  const [membership, setMembership] = useState('');
  const [application, setApplication] = useState<Application | null>(null);
  const [profile, setProfile] = useState<CreatorProfile | null>(null);
  const [products, setProducts] = useState<Product[]>([]);
  const [applications, setApplications] = useState<Application[]>([]);
  const [creators, setCreators] = useState<CreatorSummary[]>([]);
  const [adminStats, setAdminStats] = useState<AdminStats>({ pending: 0, active: 0, suspended: 0, products: 0 });
  const [reviewReasons, setReviewReasons] = useState<Record<string, string>>({});
  const [slugs, setSlugs] = useState<Record<string, string>>({});
  const [displayName, setDisplayName] = useState('');
  const [bio, setBio] = useState('');
  const [productName, setProductName] = useState('');
  const [productSlug, setProductSlug] = useState('');
  const [productDescription, setProductDescription] = useState('');
  const [productType, setProductType] = useState<'physical' | 'digital'>('physical');
  const [price, setPrice] = useState('');

  const loadPortal = useCallback(async () => {
    if (!supabase) { setLoading(false); setMessage('Supabase is not configured in this environment.'); return; }
    setLoading(true);
    const { data: auth } = await supabase.auth.getUser();
    const user = auth.user;
    if (!user) { setLoading(false); setMessage('Sign in to open your workspace.'); return; }
    setUserId(user.id);
    const [{ data: adminRow }, { data: member }, { data: ownApplication }] = await Promise.all([
      supabase.from('platform_admins').select('user_id').eq('user_id', user.id).maybeSingle(),
      supabase.from('creator_memberships').select('status').eq('user_id', user.id).maybeSingle(),
      supabase.from('creator_applications').select('id,user_id,display_name,requested_handle,about,portfolio_url,status,submitted_at').eq('user_id', user.id).order('submitted_at', { ascending: false }).limit(1).maybeSingle(),
    ]);
    setIsAdmin(Boolean(adminRow));
    setMembership(member?.status ?? '');
    setApplication((ownApplication as Application | null) ?? null);
    if (member?.status === 'active') {
      const [{ data: creatorProfile }, { data: creatorProducts }] = await Promise.all([
        supabase.from('creator_profiles').select('user_id,slug,display_name,bio').eq('user_id', user.id).maybeSingle(),
        supabase.from('products').select('id,slug,name,description,product_type,status,currency,base_price_minor,created_at').eq('creator_id', user.id).order('created_at', { ascending: false }),
      ]);
      const p = (creatorProfile as CreatorProfile | null) ?? null;
      setProfile(p); setDisplayName(p?.display_name ?? ''); setBio(p?.bio ?? '');
      setProducts((creatorProducts as Product[] | null) ?? []);
    } else {
      setProfile(null); setProducts([]);
    }
    if (adminRow) {
      const [{ data: pending }, { data: memberships }, { data: profiles }, pendingCount, activeCount, suspendedCount, productCount] = await Promise.all([
        supabase.from('creator_applications').select('id,user_id,display_name,requested_handle,about,portfolio_url,status,submitted_at').eq('status', 'pending').order('submitted_at', { ascending: true }),
        supabase.from('creator_memberships').select('user_id,status,approved_at').order('approved_at', { ascending: false }),
        supabase.from('creator_profiles').select('user_id,slug,display_name'),
        supabase.from('creator_applications').select('id', { count: 'exact', head: true }).eq('status', 'pending'),
        supabase.from('creator_memberships').select('user_id', { count: 'exact', head: true }).eq('status', 'active'),
        supabase.from('creator_memberships').select('user_id', { count: 'exact', head: true }).eq('status', 'suspended'),
        supabase.from('products').select('id', { count: 'exact', head: true }),
      ]);
      setApplications((pending as Application[] | null) ?? []);
      const profileByUser = new Map((profiles ?? []).map(row => [row.user_id, row]));
      setCreators((memberships ?? []).flatMap(row => {
        const creator = profileByUser.get(row.user_id);
        return creator ? [{ user_id: row.user_id, slug: creator.slug, display_name: creator.display_name, status: row.status as 'active' | 'suspended', approved_at: row.approved_at }] : [];
      }));
      setAdminStats({ pending: pendingCount.count ?? 0, active: activeCount.count ?? 0, suspended: suspendedCount.count ?? 0, products: productCount.count ?? 0 });
    } else {
      setApplications([]); setCreators([]);
    }
    setLoading(false);
  }, []);

  useEffect(() => { void loadPortal(); }, [loadPortal]);

  async function saveProfile(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !userId || !profile) return;
    setMessage('Saving profile…');
    const { error } = await supabase.from('creator_profiles')
      .update({ display_name: displayName.trim(), bio: bio.trim() }).eq('user_id', userId);
    setMessage(error ? error.message : 'Creator profile saved.');
    if (!error) await loadPortal();
  }

  async function createProduct(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !userId) return;
    const minor = Math.round(Number(price) * 100);
    if (!Number.isFinite(minor) || minor < 0) { setMessage('Enter a valid non-negative price.'); return; }
    setMessage('Creating draft…');
    const { error } = await supabase.from('products').insert({
      creator_id: userId, slug: productSlug.trim().toLowerCase(), name: productName.trim(),
      description: productDescription.trim(), product_type: productType, currency: 'KES', base_price_minor: minor,
    });
    setMessage(error ? error.message : 'Draft product created. It is not published or available for sale.');
    if (!error) { setProductName(''); setProductSlug(''); setProductDescription(''); setPrice(''); await loadPortal(); }
  }

  async function approve(app: Application) {
    if (!supabase) return;
    const slug = (slugs[app.id] || app.requested_handle).trim().toLowerCase();
    setMessage('Submitting guarded approval…');
    const { error } = await supabase.rpc('approve_creator_application', { application_id: app.id, creator_slug: slug });
    setMessage(error ? error.message : `Approved ${app.display_name}. The creator membership and marketplace profile were created.`);
    if (!error) await loadPortal();
  }

  async function reject(app: Application) {
    if (!supabase) return;
    const reason = (reviewReasons[app.id] || '').trim();
    if (reason.length < 5) { setMessage('Enter a review reason of at least 5 characters before rejecting.'); return; }
    setMessage('Submitting guarded rejection…');
    const { error } = await supabase.rpc('reject_creator_application', { application_id: app.id, reason });
    setMessage(error ? error.message : `Rejected ${app.display_name}. The review reason was recorded.`);
    if (!error) await loadPortal();
  }

  async function changeCreatorAccess(creator: CreatorSummary) {
    if (!supabase) return;
    const action = creator.status === 'active' ? 'suspend_creator_membership' : 'reactivate_creator_membership';
    const next = creator.status === 'active' ? 'suspended' : 'active';
    setMessage(`Submitting guarded creator ${next} action…`);
    const { error } = await supabase.rpc(action, { target_user_id: creator.user_id });
    setMessage(error ? error.message : `${creator.display_name} is now ${next}. The action was recorded in the admin audit log.`);
    if (!error) await loadPortal();
  }

  async function signOut() {
    if (!supabase) return;
    await supabase.auth.signOut();
    window.location.reload();
  }

  if (loading) return <section className="portal-section" id="creator-portal"><p className="eyebrow">YOUR WORKSPACE</p><h2>Loading your secure workspace…</h2></section>;

  return <section className="portal-section" id="creator-portal">
    <div className="portal-heading">
      <div><p className="eyebrow">KREATIVE POD / PRIVATE AREA</p><h2>{isAdmin ? 'Platform control.' : 'Your creative workspace.'}</h2>
      <p className="portal-intro">One shared marketplace, with private tools for creators and platform administrators.</p></div>
      <button className="portal-quiet-button" onClick={signOut}>Sign out</button>
    </div>
    {message && <p className="portal-message" role="status">{message}</p>}

    {isAdmin && <>
      <div className="admin-metrics" aria-label="Marketplace administration overview">
        <article><span>Pending applications</span><strong>{adminStats.pending}</strong></article>
        <article><span>Active creators</span><strong>{adminStats.active}</strong></article>
        <article><span>Suspended creators</span><strong>{adminStats.suspended}</strong></article>
        <article><span>Catalogue products</span><strong>{adminStats.products}</strong></article>
      </div>
      <div className="admin-panel">
        <div className="portal-subheading"><div><p className="eyebrow">PLATFORM ADMINISTRATION</p><h3>Creator application review</h3></div><span className="portal-count">{applications.length} pending</span></div>
        {applications.length === 0 ? <p className="portal-empty">No pending creator applications.</p> : applications.map(app => <article className="review-card" key={app.id}>
          <div className="review-card-head"><div><h4>{app.display_name}</h4><span className="portal-meta">Requested profile: /{app.requested_handle} · {new Date(app.submitted_at).toLocaleDateString()}</span></div><span className="review-status">PENDING</span></div>
          <p>{app.about}</p>
          {app.portfolio_url && <a href={app.portfolio_url} target="_blank" rel="noreferrer">View portfolio ↗</a>}
          <label>Approved profile handle<input value={slugs[app.id] ?? app.requested_handle} onChange={e => setSlugs(s => ({ ...s, [app.id]: e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, '-') }))} /></label>
          <label>Rejection reason<textarea rows={2} value={reviewReasons[app.id] ?? ''} onChange={e => setReviewReasons(s => ({ ...s, [app.id]: e.target.value }))} placeholder="Required only if rejecting (5–1000 characters)" /></label>
          <div className="review-actions"><button className="portal-primary" onClick={() => void approve(app)}>Approve creator</button><button className="portal-danger" onClick={() => void reject(app)}>Reject application</button></div>
        </article>)}
        <p className="portal-footnote">Every decision is performed by the platform-admin-only database RPC and written to the audit log. Client-side role visibility is not an authorization boundary.</p>
      </div>
      <div className="admin-panel">
        <div className="portal-subheading"><div><p className="eyebrow">CREATOR DIRECTORY</p><h3>Membership management</h3></div><span className="portal-count">{creators.length} creators</span></div>
        {creators.length === 0 ? <p className="portal-empty">Approved creator memberships will appear here.</p> : <div className="portal-table-wrap"><table className="portal-table"><thead><tr><th>Creator</th><th>Profile</th><th>Access</th><th>Approved</th><th>Action</th></tr></thead><tbody>{creators.map(creator => <tr key={creator.user_id}><td><strong>{creator.display_name}</strong><small>{creator.user_id.slice(0, 8)}…</small></td><td>/{creator.slug}</td><td><span className={creator.status === 'active' ? 'review-status active' : 'review-status'}>{creator.status.toUpperCase()}</span></td><td>{new Date(creator.approved_at).toLocaleDateString()}</td><td><button className={creator.status === 'active' ? 'portal-danger' : 'portal-primary'} onClick={() => void changeCreatorAccess(creator)}>{creator.status === 'active' ? 'Suspend' : 'Reactivate'}</button></td></tr>)}</tbody></table></div>}
        <p className="portal-footnote">Suspension immediately removes active-creator access under row-level security. Re-activation restores access. Every change requires a platform-admin database check and creates an audit event.</p>
      </div>
    </>}

    {membership === 'active' && profile && <div className="creator-panel">
      <div className="portal-subheading"><div><p className="eyebrow">CREATOR STUDIO</p><h3>Manage your marketplace presence</h3></div><span className="review-status active">ACTIVE CREATOR</span></div>
      <div className="portal-two-col">
        <form className="portal-form" onSubmit={saveProfile}><h4>Public creator profile</h4><label>Display name<input value={displayName} onChange={e => setDisplayName(e.target.value)} maxLength={80} required /></label><label>About your work<textarea rows={4} value={bio} onChange={e => setBio(e.target.value)} maxLength={1200} /></label><p className="portal-meta">Your page lives inside the shared marketplace: /creators/{profile.slug}</p><button className="portal-primary" type="submit">Save profile</button></form>
        <form className="portal-form" onSubmit={createProduct}><h4>Create a product draft</h4><label>Product name<input value={productName} onChange={e => setProductName(e.target.value)} maxLength={160} required /></label><label>Product handle<input value={productSlug} onChange={e => setProductSlug(e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, '-'))} pattern="[a-z0-9]+(-[a-z0-9]+)*" required /></label><label>Description<textarea rows={3} value={productDescription} onChange={e => setProductDescription(e.target.value)} maxLength={10000} /></label><div className="portal-inline-fields"><label>Type<select value={productType} onChange={e => setProductType(e.target.value as 'physical' | 'digital')}><option value="physical">Physical</option><option value="digital">Digital</option></select></label><label>Price (KES)<input type="number" min="0" step="0.01" value={price} onChange={e => setPrice(e.target.value)} required /></label></div><button className="portal-primary" type="submit">Save draft product</button></form>
      </div>
      <div className="portal-subheading product-list-heading"><div><p className="eyebrow">YOUR CATALOGUE</p><h3>Products</h3></div><span className="portal-count">{products.length} total</span></div>
      {products.length === 0 ? <p className="portal-empty">Your product drafts will appear here.</p> : <div className="portal-table-wrap"><table className="portal-table"><thead><tr><th>Product</th><th>Type</th><th>Price</th><th>Status</th></tr></thead><tbody>{products.map(product => <tr key={product.id}><td><strong>{product.name}</strong><small>/{product.slug}</small></td><td>{product.product_type}</td><td>{product.currency} {(product.base_price_minor / 100).toFixed(2)}</td><td><span className="review-status">{product.status.toUpperCase()}</span></td></tr>)}</tbody></table></div>}
      <div className="portal-notice"><strong>Not enabled yet:</strong> order fulfilment, customer records, earnings, commissions and payouts. These will remain unavailable until their database workflows and security tests are implemented.</div>
    </div>}

    {!isAdmin && membership !== 'active' && <div className="application-state">
      <p className="eyebrow">CREATOR ACCESS</p><h3>{application?.status === 'pending' ? 'Your application is under review.' : application?.status === 'rejected' ? 'Your application was not approved.' : membership === 'suspended' ? 'Creator access is suspended.' : 'Your creator journey starts here.'}</h3>
      <p>{application?.status === 'pending' ? 'You can return here to check the status. The review team will assess your application.' : application?.status === 'rejected' ? 'Please contact the platform team for clarification before submitting again.' : membership === 'suspended' ? 'Your creator tools and product management are unavailable while access is suspended.' : 'Submit the creator application above. Your private workspace will unlock after platform approval.'}</p>
      {application && <span className="review-status">{application.status.toUpperCase()}</span>}
    </div>}
  </section>;
}
