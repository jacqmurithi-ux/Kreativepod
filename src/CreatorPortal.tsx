import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';
import CreatorProfileEditor from './CreatorProfileEditor';

type Application = {
  id: string; user_id: string; display_name: string; requested_handle: string;
  about: string; portfolio_url: string | null; status: string; submitted_at: string;
};
type CreatorProfile = { creator_id: string; slug: string; display_name: string; bio: string | null };
type Product = {
  id: string; slug: string; name: string; description: string; product_type: 'physical' | 'digital';
  status: string; currency: string; base_price_minor: number; created_at: string;
};
type ProductVariant = { id: string; product_id: string; sku: string | null; name: string; price_minor: number; quantity_on_hand: number; quantity_reserved: number };
type ProductMedia = { id: string; product_id: string; storage_path: string; alt_text: string; sort_order: number; is_primary: boolean; signed_url: string };
const MEDIA_BUCKET = 'kp-product-media';
type CreatorSummary = { user_id: string; slug: string; display_name: string; status: 'active' | 'suspended'; approved_at: string };
type AdminStats = { members: number; pending: number; active: number; suspended: number; products: number; draft: number; review: number; published: number };
type AdminMember = { user_id: string; email: string | null; display_name: string; joined_at: string; creator_status: string | null; creator_slug: string | null; latest_application_status: string | null };
type UserNotification = { id: number; event_type: string; title: string; body: string; created_at: string; read_at: string | null };
type ReviewProduct = { id: string; creator_id: string; name: string; slug: string; description: string; product_type: 'physical' | 'digital'; currency: string; base_price_minor: number; created_at: string };

export default function CreatorPortal() {
  const [loading, setLoading] = useState(true);
  const [message, setMessage] = useState('');
  const [profileLoadIssue, setProfileLoadIssue] = useState('');
  const [userId, setUserId] = useState('');
  const [isAdmin, setIsAdmin] = useState(false);
  const [membership, setMembership] = useState('');
  const [application, setApplication] = useState<Application | null>(null);
  const [profile, setProfile] = useState<CreatorProfile | null>(null);
  const [products, setProducts] = useState<Product[]>([]);
  const [applications, setApplications] = useState<Application[]>([]);
  const [reviewProducts, setReviewProducts] = useState<ReviewProduct[]>([]);
  const [creators, setCreators] = useState<CreatorSummary[]>([]);
  const [adminStats, setAdminStats] = useState<AdminStats>({ members: 0, pending: 0, active: 0, suspended: 0, products: 0, draft: 0, review: 0, published: 0 });
  const [adminMembers, setAdminMembers] = useState<AdminMember[]>([]);
  const [memberSearch, setMemberSearch] = useState('');
  const [notifications, setNotifications] = useState<UserNotification[]>([]);
  const [reviewReasons, setReviewReasons] = useState<Record<string, string>>({});
  const [productReviewReasons, setProductReviewReasons] = useState<Record<string, string>>({});
  const [slugs, setSlugs] = useState<Record<string, string>>({});
  const [productName, setProductName] = useState('');
  const [productSlug, setProductSlug] = useState('');
  const [productDescription, setProductDescription] = useState('');
  const [productType, setProductType] = useState<'physical' | 'digital'>('physical');
  const [price, setPrice] = useState('');
  const [variants, setVariants] = useState<ProductVariant[]>([]);
  const [media, setMedia] = useState<ProductMedia[]>([]);
  const [selectedProductId, setSelectedProductId] = useState('');
  const [editName, setEditName] = useState('');
  const [editSlug, setEditSlug] = useState('');
  const [editDescription, setEditDescription] = useState('');
  const [editType, setEditType] = useState<'physical' | 'digital'>('physical');
  const [editPrice, setEditPrice] = useState('');
  const [variantName, setVariantName] = useState('');
  const [variantSku, setVariantSku] = useState('');
  const [variantPrice, setVariantPrice] = useState('');
  const [stockDrafts, setStockDrafts] = useState<Record<string, string>>({});
  const [mediaAlt, setMediaAlt] = useState('');
  const [mediaBusy, setMediaBusy] = useState(false);

  const loadPortal = useCallback(async () => {
    if (!supabase) { setLoading(false); setMessage('Supabase is not configured in this environment.'); return; }
    setLoading(true);
    const { data: auth } = await supabase.auth.getUser();
    const user = auth.user;
    if (!user) { setLoading(false); setMessage('Sign in to open your workspace.'); return; }
    setUserId(user.id);
    const [{ data: adminRow }, { data: member }, { data: ownApplication }] = await Promise.all([
      supabase.from('kp_creator_members').select('creator_id,status').eq('user_id', user.id).eq('status', 'active').maybeSingle(),
      supabase.from('kp_creator_members').select('status').eq('user_id', user.id).maybeSingle(),
      supabase.from('kp_creator_applications').select('id,applicant_user_id,display_name,business_name,category,bio,public_link,location_label,status,reviewer_user_id,reviewed_at,created_at').eq('applicant_user_id', user.id).order('created_at', { ascending: false }).limit(1).maybeSingle(),
    ]);
    setIsAdmin(Boolean(adminRow));
    setMembership(member?.status ?? '');
    setApplication(ownApplication ? {
      id: ownApplication.id, user_id: ownApplication.applicant_user_id,
      display_name: ownApplication.display_name, requested_handle: '',
      about: ownApplication.bio, portfolio_url: ownApplication.public_link,
      status: ownApplication.status, submitted_at: ownApplication.created_at,
    } : null);
    if (member?.status === 'active') {
      const creatorId = member?.creator_id;
      const [{ data: creatorProfile, error: creatorProfileError }, { data: creatorProducts, error: creatorProductsError }] = await Promise.all([
        creatorId
          ? supabase.from('kp_creators').select('id,slug,display_name,bio').eq('id', creatorId).maybeSingle()
          : Promise.resolve({ data: null, error: new Error('Active creator membership has no creator_id.') }),
        creatorId
          ? supabase.from('kp_products').select('id,creator_id,category_id,title,slug,description,price_kes,status,condition,created_at').eq('creator_id', creatorId).order('created_at', { ascending: false })
          : Promise.resolve({ data: [], error: null }),
      ]);
      const p = creatorProfile ? {
        creator_id: creatorProfile.id, slug: creatorProfile.slug,
        display_name: creatorProfile.display_name, bio: creatorProfile.bio ?? '',
      } as CreatorProfile : null;
      setProfile(p);
      setProfileLoadIssue(creatorProfileError?.message ?? (!p ? 'Your active creator membership has no readable creator profile. Please contact marketplace support; your access has not been changed.' : ''));
      if (creatorProductsError) setMessage(`Your profile loaded, but products could not be loaded: ${creatorProductsError.message}`);
      const productRows = ((creatorProducts as Array<{id:string;slug:string;title:string;description:string;status:string;price_kes:number;created_at:string}> | null) ?? []).map(row => ({
        id: row.id, slug: row.slug, name: row.title, description: row.description,
        product_type: 'physical' as const, status: row.status, currency: 'KES',
        base_price_minor: row.price_kes * 100, created_at: row.created_at,
      }));
      setProducts(productRows);
      if (productRows.length) {
        const ids = productRows.map(row => row.id);
        setSelectedProductId(current => ids.includes(current) ? current : ids[0]);
        const [{ data: variantRows }, { data: mediaRows }] = await Promise.all([
          supabase.from('kp_product_variants').select('id,product_id,creator_id,sku,size_label,color_label,attributes,price_override_kes').in('product_id', ids),
          Promise.resolve({ data: [] }),
        ]);
        const rawVariants = variantRows ?? [];
        const variantIds = rawVariants.map(row => row.id);
        const { data: stocks } = variantIds.length
          ? await supabase.from('kp_variant_inventory').select('variant_id,quantity_on_hand,quantity_reserved').in('variant_id', variantIds)
          : { data: [] };
        const stockMap = new Map((stocks ?? []).map(row => [row.variant_id, row]));
        const productPriceById = new Map(productRows.map(row => [row.id, row.base_price_minor]));
        const fullVariants = rawVariants.map(row => {
          const stock = stockMap.get(row.id);
          const labels = [row.size_label, row.color_label].filter(Boolean);
          return {
            id: row.id, product_id: row.product_id, sku: row.sku,
            name: labels.length ? labels.join(' / ') : 'Default variant',
            price_minor: row.price_override_kes == null
              ? (productPriceById.get(row.product_id) ?? 0)
              : Number(row.price_override_kes) * 100,
            quantity_on_hand: stock?.quantity_on_hand ?? 0,
            quantity_reserved: stock?.quantity_reserved ?? 0,
          };
        }) as ProductVariant[];
        setVariants(fullVariants);
        setStockDrafts(Object.fromEntries(fullVariants.map(row => [row.id, String(row.quantity_on_hand)])));
        setMedia([]);
      } else {
        setSelectedProductId(''); setVariants([]); setMedia([]);
      }
    } else {
      setProfile(null); setProfileLoadIssue(''); setProducts([]); setVariants([]); setMedia([]); setSelectedProductId('');
    }
    if (adminRow) {
      const [{ data: pending }, { data: memberships }, { data: profiles }, { data: stats }, { data: members }, { data: inbox }, { data: pendingProducts }] = await Promise.all([
        supabase.from('creator_applications').select('id,user_id,display_name,requested_handle,about,portfolio_url,status,submitted_at').eq('status', 'pending').order('submitted_at', { ascending: true }),
        supabase.from('creator_memberships').select('user_id,status,approved_at').order('approved_at', { ascending: false }),
        supabase.from('creator_profiles').select('user_id,slug,display_name'),
        supabase.rpc('admin_platform_statistics'),
        supabase.rpc('admin_list_members', { p_query: null, p_limit: 50, p_offset: 0 }),
        supabase.from('user_notifications').select('id,event_type,title,body,created_at,read_at').order('created_at', { ascending: false }).limit(8),
        supabase.from('products').select('id,creator_id,name,slug,description,product_type,currency,base_price_minor,created_at').eq('status', 'pending_review').order('created_at', { ascending: true }),
      ]);
      setApplications((pending as Application[] | null) ?? []);
      setReviewProducts((pendingProducts as ReviewProduct[] | null) ?? []);
      const profileByUser = new Map((profiles ?? []).map(row => [row.user_id, row]));
      setCreators((memberships ?? []).flatMap(row => {
        const creator = profileByUser.get(row.user_id);
        return creator ? [{ user_id: row.user_id, slug: creator.slug, display_name: creator.display_name, status: row.status as 'active' | 'suspended', approved_at: row.approved_at }] : [];
      }));
      const totals = (stats ?? {}) as Record<string, number>;
      setAdminStats({
        members: totals.members_total ?? 0,
        pending: totals.applications_pending ?? 0,
        active: totals.creators_active ?? 0,
        suspended: totals.creators_suspended ?? 0,
        products: totals.products_total ?? 0,
        draft: totals.products_draft ?? 0,
        review: totals.products_pending_review ?? 0,
        published: totals.products_published ?? 0,
      });
      setAdminMembers((members as AdminMember[] | null) ?? []);
      setNotifications((inbox as UserNotification[] | null) ?? []);
    } else {
      setApplications([]); setReviewProducts([]); setCreators([]); setAdminMembers([]); setNotifications([]);
    }
    setLoading(false);
  }, []);

  useEffect(() => { void loadPortal(); }, [loadPortal]);

  async function searchMembers() {
    if (!supabase || !isAdmin) return;
    const { data, error } = await supabase.rpc('admin_list_members', {
      p_query: memberSearch.trim() || null, p_limit: 50, p_offset: 0,
    });
    if (error) { setMessage(error.message); return; }
    setAdminMembers((data as AdminMember[] | null) ?? []);
  }

  async function markNotificationRead(notification: UserNotification) {
    if (!supabase || notification.read_at) return;
    const { error } = await supabase.rpc('mark_notification_read', { notification_id: notification.id });
    if (error) { setMessage(error.message); return; }
    setNotifications(rows => rows.map(row => row.id === notification.id ? { ...row, read_at: new Date().toISOString() } : row));
  }

  async function createProduct(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !userId) return;
    const minor = Math.round(Number(price) * 100);
    if (!Number.isFinite(minor) || minor < 0) { setMessage('Enter a valid non-negative price.'); return; }
    setMessage('Creating draft…');
    const { data: created, error } = await supabase.from('products').insert({
      creator_id: userId, slug: productSlug.trim().toLowerCase(), name: productName.trim(),
      description: productDescription.trim(), product_type: productType, currency: 'KES', base_price_minor: minor,
    }).select('id').single();
    if (error || !created) { setMessage(error?.message ?? 'Could not create product.'); return; }
    const { data: variant, error: variantError } = await supabase.from('product_variants').insert({
      product_id: created.id, name: 'Default', price_minor: minor, attributes: {},
    }).select('id').single();
    if (variantError || !variant) { setMessage(variantError?.message ?? 'Product created; default variant needs attention.'); await loadPortal(); return; }
    const { error: stockError } = await supabase.from('inventory').insert({ variant_id: variant.id, quantity_on_hand: 0 });
    setMessage(stockError ? stockError.message : 'Draft product created with a default variant and zero stock. It is not published.');
    setProductName(''); setProductSlug(''); setProductDescription(''); setPrice('');
    await loadPortal();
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

  async function submitProduct(product: Product) {
    if (!supabase) return;
    const { count, error: mediaError } = await supabase.from('product_media').select('id', { count: 'exact', head: true }).eq('product_id', product.id);
    if (mediaError) { setMessage(mediaError.message); return; }
    if (!count) { setMessage('Add at least one product photo before submitting this product for review.'); return; }
    setMessage('Submitting product for review…');
    const { error } = await supabase.rpc('submit_product_for_review', { p_product_id: product.id });
    setMessage(error ? error.message : 'Product submitted. It is now locked while the platform team reviews it.');
    if (!error) await loadPortal();
  }

  async function publishProductImages(productIds: string[]) {
    if (!supabase || !isAdmin || productIds.length === 0) return 0;
    const { data, error } = await supabase.functions.invoke('admin-publish-product-media', {
      body: { product_ids: productIds },
    });
    if (error) throw error;
    const results = Array.isArray(data?.results) ? data.results : [];
    const failures = results.filter((result: { outcome?: string }) =>
      !['copied', 'already_present'].includes(result.outcome ?? ''),
    );
    if (failures.length || results.length !== productIds.length) {
      const detail = failures.map((result: { error?: string }) => result.error ?? 'publication_failed').join(', ');
      throw new Error(detail || 'The publication function did not process every eligible product.');
    }
    return results.length;
  }

  async function decideProduct(product: ReviewProduct, approveProduct: boolean) {
    if (!supabase || !isAdmin) return;
    const reason = (productReviewReasons[product.id] ?? '').trim();
    if (!approveProduct && reason.length < 5) {
      setMessage('Enter a rejection reason of at least 5 characters.');
      return;
    }
    setMessage(approveProduct ? 'Approving product, then publishing its approved photo…' : 'Rejecting product…');
    const { error } = await supabase.rpc('admin_review_product', {
      p_product_id: product.id, approve: approveProduct, reason: approveProduct ? null : reason,
    });
    if (error) {
      setMessage(error.message);
    } else if (approveProduct) {
      try {
        const copied = await publishProductImages([product.id]);
        setMessage(`Approved ${product.name}. ${copied} product photo(s) are publicly available; publication was audited. Checkout remains disabled.`);
      } catch (publicationError) {
        const detail = publicationError instanceof Error ? publicationError.message : 'Unknown publication error';
        setMessage(`Product approved, but public photo publication needs retry: ${detail}. Use “Prepare existing product photos” to retry safely.`);
      }
    } else {
      setMessage(`Rejected ${product.name}. The creator has received your feedback.`);
    }
    if (!error) await loadPortal();
  }

  async function publishExistingProductImages() {
    if (!supabase || !isAdmin) return;
    setMessage('Preparing photos for existing published products…');
    const { data: published, error: productsError } = await supabase.from('products')
      .select('id').eq('status', 'published');
    if (productsError) { setMessage(productsError.message); return; }
    const productIds = (published ?? []).map(row => row.id);
    if (!productIds.length) { setMessage('There are no published products to update.'); return; }
    const { data: primaryRows, error: mediaError } = await supabase.from('product_media')
      .select('product_id').in('product_id', productIds).eq('is_primary', true);
    if (mediaError) { setMessage(mediaError.message); return; }
    const eligibleIds = [...new Set((primaryRows ?? []).map(row => row.product_id))];
    if (!eligibleIds.length) { setMessage('No published products with a primary photo were found.'); return; }
    try {
      const copied = await publishProductImages(eligibleIds);
      setMessage(`Published or verified ${copied} existing product photo(s). Every result was audited; private originals remain unchanged.`);
    } catch (publicationError) {
      const detail = publicationError instanceof Error ? publicationError.message : 'Unknown publication error';
      setMessage(`Some product photos still need attention: ${detail}. Existing public objects were not overwritten.`);
    }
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

  const selectedProduct = products.find(row => row.id === selectedProductId) ?? null;
  const selectedVariants = variants.filter(row => row.product_id === selectedProductId);
  const selectedMedia = media.filter(row => row.product_id === selectedProductId);
  const editable = Boolean(selectedProduct && ['draft', 'rejected', 'published'].includes(selectedProduct.status));
  const mediaEditable = Boolean(selectedProduct && ['draft', 'rejected'].includes(selectedProduct.status));

  useEffect(() => {
    if (!selectedProduct) return;
    setEditName(selectedProduct.name); setEditSlug(selectedProduct.slug);
    setEditDescription(selectedProduct.description); setEditType(selectedProduct.product_type);
    setEditPrice((selectedProduct.base_price_minor / 100).toFixed(2));
  }, [selectedProductId]);

  async function saveProduct(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !selectedProduct) return;
    const amount = Math.round(Number(editPrice) * 100);
    if (!Number.isSafeInteger(amount) || amount < 0) { setMessage('Enter a valid price.'); return; }
    const { error } = await supabase.from('products').update({
      name: editName.trim(), slug: editSlug.trim().toLowerCase(), description: editDescription.trim(),
      product_type: editType, base_price_minor: amount,
    }).eq('id', selectedProduct.id);
    setMessage(error ? error.message : selectedProduct.status === 'published' ? 'Published product updated. Changes are live immediately.' : 'Product draft updated. New product publication still requires review.');
    if (!error) await loadPortal();
  }

  async function addVariant(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !selectedProduct) return;
    const amount = Math.round(Number(variantPrice) * 100);
    if (!variantName.trim() || !Number.isSafeInteger(amount) || amount < 0) { setMessage('Enter a valid variant and price.'); return; }
    const { data: variant, error } = await supabase.from('product_variants').insert({
      product_id: selectedProduct.id, name: variantName.trim(), sku: variantSku.trim() || null, price_minor: amount, attributes: {},
    }).select('id').single();
    if (error || !variant) { setMessage(error?.message ?? 'Variant could not be added.'); return; }
    const { error: stockError } = await supabase.from('inventory').insert({ variant_id: variant.id, quantity_on_hand: 0 });
    setMessage(stockError ? stockError.message : 'Variant added with zero stock.');
    setVariantName(''); setVariantSku(''); setVariantPrice(''); await loadPortal();
  }

  async function saveVariant(variant: ProductVariant) {
    if (!supabase) return;
    const name = window.prompt('Variant name', variant.name);
    if (name === null) return;
    const sku = window.prompt('SKU (leave blank for none)', variant.sku ?? '');
    if (sku === null) return;
    const priceText = window.prompt('Variant price in KES', (variant.price_minor / 100).toFixed(2));
    if (priceText === null) return;
    const amount = Math.round(Number(priceText) * 100);
    if (!name.trim() || !Number.isSafeInteger(amount) || amount < 0) { setMessage('Invalid variant name or price.'); return; }
    const { error } = await supabase.from('product_variants').update({ name: name.trim(), sku: sku.trim() || null, price_minor: amount }).eq('id', variant.id);
    setMessage(error ? error.message : 'Variant saved.'); if (!error) await loadPortal();
  }

  async function saveStock(variant: ProductVariant) {
    if (!supabase) return;
    const quantity = Number(stockDrafts[variant.id]);
    if (!Number.isSafeInteger(quantity) || quantity < variant.quantity_reserved) { setMessage(`Stock must be a whole number and at least ${variant.quantity_reserved} reserved units.`); return; }
    const { data: updated, error } = await supabase.from('inventory')
      .update({ quantity_on_hand: quantity })
      .eq('variant_id', variant.id)
      .select('variant_id')
      .maybeSingle();
    if (error) {
      setMessage(error.message);
      return;
    }
    if (!updated) {
      setMessage('Stock record was not found. Refresh the workspace and try again.');
      return;
    }
    setMessage('On-hand stock updated. Reserved quantities remain server-controlled.');
    await loadPortal();
  }

  async function uploadMedia(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !selectedProduct || !userId) return;
    const form = event.currentTarget;
    const input = form.elements.namedItem('product-image') as HTMLInputElement | null;
    const file = input?.files?.[0];
    if (!file) { setMessage('Choose an image first.'); return; }
    const allowed = ['image/jpeg', 'image/png', 'image/webp', 'image/avif'];
    if (!allowed.includes(file.type) || file.size > 5 * 1024 * 1024) { setMessage('Use JPEG, PNG, WebP or AVIF up to 5 MB.'); return; }
    const ext = file.type === 'image/jpeg' ? 'jpg' : file.type.split('/')[1];
    const path = `${userId}/${selectedProduct.id}/${crypto.randomUUID()}.${ext}`;
    setMediaBusy(true);
    const { error: uploadError } = await supabase.storage.from(MEDIA_BUCKET).upload(path, file, { contentType: file.type });
    if (uploadError) { setMediaBusy(false); setMessage(uploadError.message); return; }
    const { error } = await supabase.from('product_media').insert({
      product_id: selectedProduct.id, storage_path: path, alt_text: mediaAlt.trim(),
      sort_order: selectedMedia.length, is_primary: selectedMedia.length === 0,
    });
    if (error) await supabase.storage.from(MEDIA_BUCKET).remove([path]);
    setMediaBusy(false); setMessage(error ? error.message : 'Image uploaded to private product storage.');
    if (!error) { setMediaAlt(''); if (input) input.value = ''; await loadPortal(); }
  }

  async function deleteMedia(item: ProductMedia) {
    if (!supabase) return;
    const { error } = await supabase.from('product_media').delete().eq('id', item.id);
    if (error) { setMessage(error.message); return; }
    const { error: storageError } = await supabase.storage.from(MEDIA_BUCKET).remove([item.storage_path]);
    setMessage(storageError ? `Image record removed; storage cleanup needs retry: ${storageError.message}` : 'Product image removed.');
    await loadPortal();
  }

  async function setPrimaryMedia(item: ProductMedia) {
    if (!supabase) return;
    const { error: clearError } = await supabase.from('product_media').update({ is_primary: false }).eq('product_id', item.product_id);
    if (clearError) { setMessage(clearError.message); return; }
    const { error } = await supabase.from('product_media').update({ is_primary: true }).eq('id', item.id);
    setMessage(error ? error.message : 'Primary image updated.'); if (!error) await loadPortal();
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
        <article><span>Total members</span><strong>{adminStats.members}</strong></article>
        <article><span>Pending applications</span><strong>{adminStats.pending}</strong></article>
        <article><span>Active creators</span><strong>{adminStats.active}</strong></article>
        <article><span>Suspended creators</span><strong>{adminStats.suspended}</strong></article>
        <article><span>Total products</span><strong>{adminStats.products}</strong></article>
        <article><span>Draft products</span><strong>{adminStats.draft}</strong></article>
        <article><span>Pending review</span><strong>{adminStats.review}</strong></article>
        <article><span>Published products</span><strong>{adminStats.published}</strong></article>
      </div>
      <div className="admin-panel">
        <div className="portal-subheading"><div><p className="eyebrow">MEMBER MANAGEMENT</p><h3>Member directory</h3></div><span className="portal-count">{adminMembers.length} shown · latest 50</span></div>
        <form className="admin-member-search" onSubmit={event => { event.preventDefault(); void searchMembers(); }}>
          <label>Search by member name or email<input value={memberSearch} onChange={event => setMemberSearch(event.target.value)} maxLength={120} placeholder="Name or email address" /></label>
          <button className="portal-primary" type="submit">Search members</button>
        </form>
        {adminMembers.length === 0 ? <p className="portal-empty">No matching members found.</p> : <div className="portal-table-wrap"><table className="portal-table"><thead><tr><th>Member</th><th>Joined</th><th>Creator access</th><th>Latest application</th></tr></thead><tbody>{adminMembers.map(memberRow => <tr key={memberRow.user_id}><td><strong>{memberRow.display_name}</strong><small>{memberRow.email || 'No email on record'}</small></td><td>{new Date(memberRow.joined_at).toLocaleDateString()}</td><td>{memberRow.creator_status ? <span className={memberRow.creator_status === 'active' ? 'review-status active' : 'review-status'}>{memberRow.creator_status.toUpperCase()}</span> : 'Member'}</td><td>{memberRow.latest_application_status ?? 'None'}</td></tr>)}</tbody></table></div>}
        <p className="portal-footnote">Member records are returned only by the platform-admin-guarded directory RPC. Member account suspension is not available until a reviewed member-status model is introduced.</p>
      </div>
      <div className="admin-panel">
        <div className="portal-subheading"><div><p className="eyebrow">IN-APP UPDATES</p><h3>Notification inbox</h3></div><span className="portal-count">{notifications.filter(row => !row.read_at).length} unread</span></div>
        {notifications.length === 0 ? <p className="portal-empty">No in-app notifications yet.</p> : notifications.map(notification => <article className={notification.read_at ? 'admin-notification read' : 'admin-notification'} key={notification.id}>
          <div><strong>{notification.title}</strong><p>{notification.body}</p><small>{new Date(notification.created_at).toLocaleString()}</small></div>
          {!notification.read_at && <button className="portal-quiet-button" onClick={() => void markNotificationRead(notification)}>Mark read</button>}
        </article>)}
        <p className="portal-footnote">Notifications are private to the signed-in account. Creator approval and access changes create in-app notices from audited events; external delivery is not enabled.</p>
      </div>
      <div className="admin-panel">
        <div className="portal-subheading"><div><p className="eyebrow">STOREFRONT IMAGES</p><h3>Existing published product photos</h3></div></div>
        <p className="portal-intro">Copy approved product photos into the public storefront bucket. Private originals are retained; only already-published products are included.</p>
        <button className="portal-primary" type="button" onClick={() => void publishExistingProductImages()}>Prepare existing product photos</button>
      </div>
      <div className="admin-panel">
        <div className="portal-subheading"><div><p className="eyebrow">PRODUCT MODERATION</p><h3>Products awaiting review</h3></div><span className="portal-count">{reviewProducts.length} pending</span></div>
        {reviewProducts.length === 0 ? <p className="portal-empty">No products awaiting review.</p> : reviewProducts.map(product => <article className="review-card" key={product.id}>
          <div className="review-card-head"><div><h4>{product.name}</h4><span className="portal-meta">{product.currency} {(product.base_price_minor / 100).toFixed(2)} · {product.product_type} · submitted {new Date(product.created_at).toLocaleDateString()}</span></div><span className="review-status">PENDING REVIEW</span></div>
          <p>{product.description}</p><p className="portal-meta">Creator ID: {product.creator_id} · /products/{product.slug}</p>
          <label>Rejection feedback<textarea rows={2} value={productReviewReasons[product.id] ?? ''} onChange={e => setProductReviewReasons(s => ({ ...s, [product.id]: e.target.value }))} maxLength={1000} placeholder="Required only when rejecting (5–1000 characters)" /></label>
          <div className="review-actions"><button className="portal-primary" type="button" onClick={() => void decideProduct(product, true)}>Approve & publish</button><button className="portal-danger" type="button" onClick={() => void decideProduct(product, false)}>Reject with feedback</button></div>
        </article>)}
        <p className="portal-footnote">Approval publishes catalogue metadata and a public copy of approved photos. Private originals are retained; checkout, payments and fulfilment remain disabled.</p>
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
        <CreatorProfileEditor profile={profile} onSaved={() => { void loadPortal(); }} />
        <form className="portal-form" onSubmit={createProduct}><h4>Create a product draft</h4><label>Product name<input value={productName} onChange={e => setProductName(e.target.value)} maxLength={160} required /></label><label>Product handle<input value={productSlug} onChange={e => setProductSlug(e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, '-'))} pattern="[a-z0-9]+(-[a-z0-9]+)*" required /></label><label>Description<textarea rows={3} value={productDescription} onChange={e => setProductDescription(e.target.value)} maxLength={10000} /></label><div className="portal-inline-fields"><label>Type<select value={productType} onChange={e => setProductType(e.target.value as 'physical' | 'digital')}><option value="physical">Physical</option><option value="digital">Digital</option></select></label><label>Price (KES)<input type="number" min="0" step="0.01" value={price} onChange={e => setPrice(e.target.value)} required /></label></div><button className="portal-primary" type="submit">Save draft product</button></form>
      </div>
      <div className="portal-subheading product-list-heading"><div><p className="eyebrow">YOUR CATALOGUE</p><h3>Product management</h3></div><span className="portal-count">{products.length} total</span></div>
      {products.length === 0 ? <p className="portal-empty">Your product drafts will appear here.</p> : <div className="product-manager">
        <label>Select product<select value={selectedProductId} onChange={e => setSelectedProductId(e.target.value)}>{products.map(row => <option key={row.id} value={row.id}>{row.name} · {row.status}</option>)}</select></label>
        {selectedProduct && <>
          <div className="portal-subheading"><div><p className="eyebrow">PRODUCT EDITOR</p><h3>{selectedProduct.name}</h3></div><span className="review-status">{selectedProduct.status.toUpperCase()}</span></div>
          {editable ? <form className="portal-form product-edit-form" onSubmit={saveProduct}>
            <label>Product name<input value={editName} onChange={e => setEditName(e.target.value)} maxLength={160} required /></label>
            <label>Handle<input value={editSlug} onChange={e => setEditSlug(e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, '-'))} pattern="[a-z0-9]+(-[a-z0-9]+)*" required /></label>
            <label>Description<textarea rows={3} value={editDescription} onChange={e => setEditDescription(e.target.value)} maxLength={10000} /></label>
            <div className="portal-inline-fields"><label>Type<select value={editType} onChange={e => setEditType(e.target.value as 'physical' | 'digital')}><option value="physical">Physical</option><option value="digital">Digital</option></select></label><label>Base price (KES)<input type="number" min="0" step="0.01" value={editPrice} onChange={e => setEditPrice(e.target.value)} required /></label></div>
            <button className="portal-primary" type="submit">Save product changes</button>
          </form> : <p className="portal-notice">This product is locked while it is awaiting review. Published products can be edited by their owning active creator; changes take effect immediately. New images remain subject to the protected media-publication process.</p>}
          {selectedProduct && ['draft', 'rejected'].includes(selectedProduct.status) && <div className="product-subsection"><p className="portal-footnote">Ready for review? Add a primary image, confirm your variant and price, and submit the product to the platform team.</p><button className="portal-primary" type="button" onClick={() => void submitProduct(selectedProduct)}>Submit for review</button></div>}
          <div className="product-subsection"><div className="portal-subheading"><div><p className="eyebrow">OPTIONS & PRICING</p><h4>Variants</h4></div><span className="portal-count">{selectedVariants.length} variants</span></div>
            {selectedVariants.map(variant => <div className="variant-row" key={variant.id}><div><strong>{variant.name}</strong><small>{variant.sku || 'No SKU'} · KES {(variant.price_minor / 100).toFixed(2)}</small></div>{editable && <button className="portal-primary" type="button" onClick={() => void saveVariant(variant)}>Edit variant</button>}</div>)}
            {editable && <form className="variant-add-form" onSubmit={addVariant}><h4>Add variant</h4><div className="portal-inline-fields"><label>Name<input value={variantName} onChange={e => setVariantName(e.target.value)} required /></label><label>SKU<input value={variantSku} onChange={e => setVariantSku(e.target.value)} /></label><label>Price (KES)<input type="number" min="0" step="0.01" value={variantPrice} onChange={e => setVariantPrice(e.target.value)} required /></label></div><button className="portal-primary" type="submit">Add variant</button></form>}
          </div>
          <div className="product-subsection"><div className="portal-subheading"><div><p className="eyebrow">INVENTORY</p><h4>Stock control</h4></div><span className="portal-count">Reserved stock is locked</span></div>
            {selectedVariants.map(variant => <div className="stock-row" key={variant.id}><div><strong>{variant.name}</strong><small>{variant.quantity_reserved} reserved · {Math.max(0, variant.quantity_on_hand - variant.quantity_reserved)} available</small></div><label>On hand<input type="number" min={variant.quantity_reserved} step="1" disabled={!editable} value={stockDrafts[variant.id] ?? String(variant.quantity_on_hand)} onChange={e => setStockDrafts(v => ({ ...v, [variant.id]: e.target.value }))} /></label>{editable && <button className="portal-primary" type="button" onClick={() => void saveStock(variant)}>Save stock</button>}</div>)}
          </div>
          <div className="product-subsection"><div className="portal-subheading"><div><p className="eyebrow">PRODUCT ARTWORK</p><h4>Media library</h4></div><span className="portal-count">{selectedMedia.length} images</span></div>
            {mediaEditable && <form className="media-upload-form" onSubmit={uploadMedia}><label>Image<input name="product-image" type="file" accept="image/jpeg,image/png,image/webp,image/avif" required /></label><label>Alt text<input value={mediaAlt} onChange={e => setMediaAlt(e.target.value)} maxLength={250} placeholder="Describe the image" /></label><button className="portal-primary" type="submit" disabled={mediaBusy}>{mediaBusy ? 'Uploading…' : 'Upload private image'}</button><small>JPEG, PNG, WebP or AVIF · max 5 MB · private until publication is approved.</small></form>}
            {selectedMedia.length === 0 ? <p className="portal-empty">No product images yet.</p> : <div className="product-media-grid">{selectedMedia.map(item => <article className="product-media-card" key={item.id}>{item.signed_url ? <img src={item.signed_url} alt={item.alt_text || 'Product image'} /> : <p>Preview unavailable</p>}<p>{item.alt_text || 'No alt text'}</p>{item.is_primary && <span className="review-status active">PRIMARY</span>}{mediaEditable && <div><button type="button" className="portal-quiet-button" disabled={item.is_primary} onClick={() => void setPrimaryMedia(item)}>Make primary</button><button type="button" className="portal-danger" onClick={() => void deleteMedia(item)}>Remove</button></div>}</article>)}</div>}
          </div>
        </>}
      </div>}
      <div className="portal-notice"><strong>Still restricted:</strong> new products require moderation before publication. New artwork remains private until the protected publication process completes. Checkout, order fulfilment, earnings, commissions and payouts remain disabled.</div>
    </div>}

    {membership === 'active' && !profile && <div className="application-state" role="status">
      <p className="eyebrow">CREATOR ACCESS ACTIVE</p>
      <h3>Your workspace could not finish loading.</h3>
      <p>{profileLoadIssue || 'Your creator membership is active, but the matching profile is unavailable. Your access has not been changed.'}</p>
      <p>Try loading the workspace again. If this continues, the platform team must check the creator profile record and its read permissions.</p>
      <button className="portal-primary" type="button" onClick={() => void loadPortal()}>Retry workspace</button>
    </div>}

    {!isAdmin && membership !== 'active' && <div className="application-state">
      <p className="eyebrow">CREATOR ACCESS</p><h3>{application?.status === 'pending' ? 'Your application is under review.' : application?.status === 'rejected' ? 'Your application was not approved.' : membership === 'suspended' ? 'Creator access is suspended.' : 'Your creator journey starts here.'}</h3>
      <p>{application?.status === 'pending' ? 'You can return here to check the status. The review team will assess your application.' : application?.status === 'rejected' ? 'Please contact the platform team for clarification before submitting again.' : membership === 'suspended' ? 'Your creator tools and product management are unavailable while access is suspended.' : 'Submit the creator application above. Your private workspace will unlock after platform approval.'}</p>
      {application && <span className="review-status">{application.status.toUpperCase()}</span>}
    </div>}
  </section>;
}
