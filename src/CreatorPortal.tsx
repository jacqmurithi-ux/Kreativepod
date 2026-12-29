import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';

type Creator = { id: string; slug: string; display_name: string; bio: string | null; status: string };
type Membership = { creator_id: string; membership_role: string; status: string };
type Product = { id: string; creator_id: string; category_id: string | null; title: string; slug: string; description: string; price_kes: number; status: string; created_at: string };
type Variant = { id: string; product_id: string; creator_id: string; sku: string | null; size_label: string | null; color_label: string | null; price_override_kes: number | null };
type Category = { id: string; name: string; slug: string };
type Inventory = { variant_id: string; quantity_on_hand: number; quantity_reserved: number };

export default function CreatorPortal() {
  const [loading, setLoading] = useState(true);
  const [message, setMessage] = useState('');
  const [userId, setUserId] = useState('');
  const [creator, setCreator] = useState<Creator | null>(null);
  const [membership, setMembership] = useState<Membership | null>(null);
  const [products, setProducts] = useState<Product[]>([]);
  const [variants, setVariants] = useState<Variant[]>([]);
  const [inventory, setInventory] = useState<Inventory[]>([]);
  const [deltas, setDeltas] = useState<Record<string,string>>({});
  const [reasons, setReasons] = useState<Record<string,string>>({});
  const [categories, setCategories] = useState<Category[]>([]);
  const [title, setTitle] = useState('');
  const [slug, setSlug] = useState('');
  const [description, setDescription] = useState('');
  const [priceKes, setPriceKes] = useState('');
  const [categoryId, setCategoryId] = useState('');
  const [variantProductId, setVariantProductId] = useState('');
  const [sku, setSku] = useState('');
  const [size, setSize] = useState('');
  const [color, setColor] = useState('');
  const [busy, setBusy] = useState(false);
  const [editingProductId, setEditingProductId] = useState('');
  const [editTitle, setEditTitle] = useState('');
  const [editSlug, setEditSlug] = useState('');
  const [editDescription, setEditDescription] = useState('');
  const [editPriceKes, setEditPriceKes] = useState('');
  const [editCategoryId, setEditCategoryId] = useState('');

  const load = useCallback(async () => {
    if (!supabase) { setLoading(false); setMessage('Supabase is not configured.'); return; }
    setLoading(true); setMessage('');
    const { data: auth } = await supabase.auth.getUser();
    if (!auth.user) { setUserId(''); setInventory([]); setVariants([]); setLoading(false); setMessage('Sign in to open your creator workspace.'); return; }
    setUserId(auth.user.id);
    const { data: memberships, error: membershipError } = await supabase
      .from('kp_creator_members').select('creator_id,membership_role,status')
      .eq('user_id', auth.user.id).eq('status', 'active');
    if (membershipError) { setMessage(membershipError.message); setMembership(null); setCreator(null); setProducts([]); setVariants([]); setInventory([]); setLoading(false); return; }
    const active = (memberships ?? []) as Membership[];
    if (!active.length) {
      setMembership(null); setCreator(null); setProducts([]); setVariants([]); setInventory([]);
      setMessage('No active KREATIVE POD creator membership is linked to this account. Submit a creator application from the marketplace.');
    } else if (active.length > 1) {
      setMembership(null); setCreator(null); setProducts([]); setVariants([]); setInventory([]);
      setMessage('This account has multiple active creator memberships. Ask marketplace support to select the correct workspace before editing products.');
    } else {
      const selected = active[0]; setMembership(selected);
      const [{ data: creatorRow, error: creatorError }, { data: productRows, error: productError }, { data: categoryRows }] = await Promise.all([
        supabase.from('kp_creators').select('id,slug,display_name,bio,status').eq('id', selected.creator_id).maybeSingle(),
        supabase.from('kp_products').select('id,creator_id,category_id,title,slug,description,price_kes,status,created_at').eq('creator_id', selected.creator_id).order('created_at', { ascending: false }),
        supabase.from('kp_categories').select('id,name,slug').eq('active', true).order('sort_order'),
      ]);
      if (creatorError || productError) setMessage(creatorError?.message ?? productError?.message ?? 'Creator workspace could not be loaded.');
      const c = (creatorRow as Creator | null) ?? null; setCreator(c);
      const ps = (productRows ?? []) as Product[]; setProducts(ps);
      setCategories((categoryRows ?? []) as Category[]);
      if (ps.length) {
        const { data: variantRows, error: variantError } = await supabase.from('kp_product_variants')
          .select('id,product_id,creator_id,sku,size_label,color_label,price_override_kes')
          .in('product_id', ps.map(p => p.id));
        if (variantError) { setMessage(variantError.message); setVariants([]); setInventory([]); } else setVariants((variantRows ?? []) as Variant[]);
        const ids = (variantRows ?? []).map((v: Variant) => v.id);
        if (ids.length) {
          const { data: stockRows, error: stockError } = await supabase.from('kp_variant_inventory').select('variant_id,quantity_on_hand,quantity_reserved').in('variant_id', ids);
          if (stockError) setMessage(stockError.message);
          setInventory((stockRows ?? []) as Inventory[]);
        } else setInventory([]);
      } else { setVariants([]); setInventory([]); }
    }
    setLoading(false);
  }, []);

  useEffect(() => { void load(); }, [load]);

  async function createProduct(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !creator || !membership) return;
    const kes = Number(priceKes);
    if (!Number.isSafeInteger(kes) || kes < 0) { setMessage('Enter a whole, non-negative KES price.'); return; }
    const cleanSlug = slug.trim().toLowerCase();
    if (!/^[a-z0-9]+(-[a-z0-9]+)*$/.test(cleanSlug)) { setMessage('Use a lowercase URL slug with letters, numbers and single hyphens.'); return; }
    setBusy(true); setMessage('Creating a draft in the hosted marketplace catalogue…');
    const { data, error } = await supabase.from('kp_products').insert({
      creator_id: creator.id, category_id: categoryId || null, title: title.trim(),
      slug: cleanSlug, description: description.trim(), price_kes: kes, status: 'draft',
    }).select('id').single();
    setBusy(false);
    if (error || !data) { setMessage(error?.message ?? 'Draft could not be created.'); return; }
    setTitle(''); setSlug(''); setDescription(''); setPriceKes(''); setCategoryId('');
    setVariantProductId(data.id);
    setMessage('Draft created. Add at least one variant before requesting review.');
    await load();
  }

  function beginEdit(product: Product) {
    setEditingProductId(product.id);
    setEditTitle(product.title);
    setEditSlug(product.slug);
    setEditDescription(product.description ?? '');
    setEditPriceKes(String(product.price_kes));
    setEditCategoryId(product.category_id ?? '');
  }

  async function saveProduct(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !creator || !editingProductId) return;
    const kes = Number(editPriceKes);
    const cleanSlug = editSlug.trim().toLowerCase();
    if (!Number.isSafeInteger(kes) || kes < 0) {
      setMessage('Enter a whole, non-negative KES price.');
      return;
    }
    if (!/^[a-z0-9]+(-[a-z0-9]+)*$/.test(cleanSlug)) {
      setMessage('Use a lowercase URL slug with letters, numbers and single hyphens.');
      return;
    }
    if (editTitle.trim().length < 2) {
      setMessage('Product title must contain at least two characters.');
      return;
    }
    setBusy(true);
    const { error } = await supabase.from('kp_products').update({
      title: editTitle.trim(),
      slug: cleanSlug,
      description: editDescription.trim(),
      price_kes: kes,
      category_id: editCategoryId || null,
    }).eq('id', editingProductId).eq('creator_id', creator.id);
    setBusy(false);
    if (error) {
      setMessage(error.message);
      return;
    }
    setEditingProductId('');
    setMessage('Product changes saved. Its existing publication status was not changed.');
    await load();
  }

  async function addVariant(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !creator || !membership || !variantProductId) return;
    setBusy(true);
    const { error } = await supabase.from('kp_product_variants').insert({
      product_id: variantProductId, creator_id: creator.id, sku: sku.trim() || null,
      size_label: size.trim() || null, color_label: color.trim() || null, attributes: {},
    });
    setBusy(false);
    if (error) { setMessage(error.message); return; }
    setSku(''); setSize(''); setColor('');
    setMessage('Variant added. The hosted inventory trigger owns initial stock creation; this screen does not write stock directly.');
    await load();
  }

  async function submitForReview(productId: string) {
    if (!supabase) return; setBusy(true);
    const { error } = await supabase.rpc('kp_submit_product_for_review', { p_product_id: productId });
    setBusy(false); if (error) { setMessage(error.message); return; }
    setMessage('Product submitted for marketplace review.'); await load();
  }

  async function adjustStock(variantId: string) {
    if (!supabase) return; const delta = Number(deltas[variantId]); const reason = (reasons[variantId] ?? '').trim();
    if (!Number.isSafeInteger(delta) || delta === 0) { setMessage('Enter a non-zero whole-unit adjustment.'); return; }
    if (reason.length < 4 || reason.length > 500) { setMessage('Enter a reason between 4 and 500 characters.'); return; }
    setBusy(true); const { error } = await supabase.rpc('kp_adjust_variant_inventory', { p_variant_id: variantId, p_delta: delta, p_reason: reason });
    setBusy(false); if (error) { setMessage(error.message); return; }
    setDeltas(s => ({...s,[variantId]:''})); setReasons(s => ({...s,[variantId]:''}));
    setMessage('Inventory adjustment recorded and audited.'); await load();
  }

  if (loading) return <section className="portal-section" aria-live="polite"><p className="eyebrow">CREATOR WORKSPACE</p><h2>Loading your workspace…</h2></section>;
  if (!userId) return <section className="portal-section"><p className="eyebrow">CREATOR WORKSPACE</p><h2>Sign in to continue</h2><p>{message}</p></section>;

  return <section className="portal-section" id="creator-workspace">
    <div className="section-heading"><div><p className="eyebrow">KREATIVE POD CREATOR</p><h2>Your creator <em>workspace.</em></h2></div>
      <p>Connected to the verified hosted KREATIVE POD marketplace schema. Stock and approval controls remain guarded by the hosted platform.</p></div>
    {creator && membership ? <>
      <div className="portal-card"><p className="eyebrow">CREATOR PROFILE · READ ONLY</p><h3>{creator.display_name}</h3>
        <p>/creator/{creator.slug} · {creator.status} · {membership.membership_role}</p>
        <p>{creator.bio || 'No public biography is recorded.'}</p>
        <small>Profile editing and avatar/cover uploads are unavailable until hosted profile fields and a dedicated marketplace media policy are verified.</small></div>
      <div className="portal-card"><p className="eyebrow">YOUR PRODUCTS</p><h3>{products.length} catalogue products</h3>
        {products.length ? <div className="portal-product-list">{products.map(product => <article className="portal-product-row" key={product.id}>
          <div><strong>{product.title}</strong><p>/{product.slug} · KSh {product.price_kes.toLocaleString('en-KE')} · {product.status}</p>
            <small>{variants.filter(v => v.product_id === product.id).length} variants · {product.description}</small></div>
          <div><button type="button" className="portal-quiet-button" onClick={() => setVariantProductId(product.id)}>Add variant</button>{['draft','rejected'].includes(product.status) && <button type="button" className="portal-quiet-button" disabled={busy} onClick={() => void submitForReview(product.id)}>Submit for review</button>}{['draft','rejected','published'].includes(product.status) && <button type="button" className="portal-quiet-button" disabled={busy} onClick={() => beginEdit(product)}>Edit product</button>}</div>
          {editingProductId === product.id && <form className="portal-form" onSubmit={saveProduct}>
            <label>Product title<input value={editTitle} onChange={e => setEditTitle(e.target.value)} minLength={2} maxLength={160} required /></label>
            <label>URL slug<input value={editSlug} onChange={e => setEditSlug(e.target.value)} maxLength={160} required /></label>
            <label>Description<textarea value={editDescription} onChange={e => setEditDescription(e.target.value)} maxLength={5000} rows={3} /></label>
            <label>Price (KES, whole shillings)<input type="number" min="0" step="1" value={editPriceKes} onChange={e => setEditPriceKes(e.target.value)} required /></label>
            <label>Category<select value={editCategoryId} onChange={e => setEditCategoryId(e.target.value)}><option value="">Uncategorised</option>{categories.map(c => <option key={c.id} value={c.id}>{c.name}</option>)}</select></label>
            <div><button className="portal-primary" type="submit" disabled={busy}>{busy ? 'Saving…' : 'Save product changes'}</button><button className="portal-quiet-button" type="button" onClick={() => setEditingProductId('')}>Cancel</button></div>
          </form>}
        </article>)}</div> : <p>No products have been created in this creator workspace.</p>}
      </div>
      <div className="portal-card"><p className="eyebrow">CREATE DRAFT</p><h3>List a product</h3>
        <form className="portal-form" onSubmit={createProduct}>
          <label>Product title<input value={title} onChange={e => { setTitle(e.target.value); setSlug(e.target.value.toLowerCase().trim().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '')); }} minLength={2} maxLength={160} required /></label>
          <label>URL slug<input value={slug} onChange={e => setSlug(e.target.value)} maxLength={160} required /></label>
          <label>Description<textarea value={description} onChange={e => setDescription(e.target.value)} maxLength={5000} rows={3} /></label>
          <label>Price (KES, whole shillings)<input type="number" min="0" step="1" value={priceKes} onChange={e => setPriceKes(e.target.value)} required /></label>
          <label>Category<select value={categoryId} onChange={e => setCategoryId(e.target.value)}><option value="">Uncategorised</option>{categories.map(c => <option key={c.id} value={c.id}>{c.name}</option>)}</select></label>
          <button className="portal-primary" type="submit" disabled={busy}>{busy ? 'Creating…' : 'Create draft'}</button>
        </form>
      </div>
      <div className="portal-card"><p className="eyebrow">PRODUCT VARIANTS</p><h3>Add a variant</h3>
        <form className="portal-form" onSubmit={addVariant}>
          <label>Draft product<select value={variantProductId} onChange={e => setVariantProductId(e.target.value)} required><option value="">Select product</option>{products.filter(p => ['draft','pending_review'].includes(p.status)).map(p => <option key={p.id} value={p.id}>{p.title}</option>)}</select></label>
          <label>SKU (optional)<input value={sku} onChange={e => setSku(e.target.value)} maxLength={80} /></label>
          <label>Size / option<input value={size} onChange={e => setSize(e.target.value)} maxLength={80} /></label>
          <label>Colour<input value={color} onChange={e => setColor(e.target.value)} maxLength={80} /></label>
          <button className="portal-primary" type="submit" disabled={busy || !variantProductId}>{busy ? 'Saving…' : 'Add variant'}</button>
        </form>
      </div>
      <div className="portal-card"><p className="eyebrow">INVENTORY CONTROLS</p><h3>Variant stock</h3>
        {variants.map(v => { const stock = inventory.find(i => i.variant_id === v.id); return <article className="portal-product-row" key={v.id}>
          <div><strong>{v.sku || v.size_label || v.color_label || 'Variant'}</strong><p>On hand: {stock?.quantity_on_hand ?? '—'} · Reserved: {stock?.quantity_reserved ?? '—'} · Available: {stock ? stock.quantity_on_hand-stock.quantity_reserved : '—'}</p></div>
          <div className="portal-form"><label>Adjustment (+/-)<input type="number" step="1" value={deltas[v.id] ?? ''} onChange={e=>setDeltas(s=>({...s,[v.id]:e.target.value}))}/></label>
          <label>Reason<input value={reasons[v.id] ?? ''} maxLength={500} onChange={e=>setReasons(s=>({...s,[v.id]:e.target.value}))}/></label>
          <button className="portal-quiet-button" type="button" disabled={busy} onClick={()=>void adjustStock(v.id)}>Apply audited adjustment</button></div></article>; })}
        <small>Stock changes use the existing guarded RPC with reserved-stock validation and audit logging.</small>
      </div>
      <div className="portal-card"><p className="eyebrow">PROFILE & MEDIA</p><h3>Public creator details</h3>
        <p>Profile identity is shown above. Editing and avatar, cover or product-media uploads remain disabled because no dedicated KREATIVE POD media bucket or product-media relation is verified. Timau shop storage is not accessed.</p></div>
    </> : <div className="portal-card"><h3>Creator access not active</h3><p>{message}</p></div>}
    {message && <p className="form-feedback" role="status">{message}</p>}
    <button type="button" className="portal-quiet-button" onClick={() => void load()}>Refresh workspace</button>
  </section>;
}
