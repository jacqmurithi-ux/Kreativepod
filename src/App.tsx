import { useEffect, useMemo, useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';
import CreatorPortal from './CreatorPortal';
import ProviderPortal from './ProviderPortal';
import MemberExperience from './MemberExperience';
import ProductCard from './ProductCard';
import CreatorDirectory, { CreatorProfilePage, type PublicCreator } from './CreatorDirectory';
import CartPanel, { AddToCartButton } from './CommerceCart';
import { mapKpCategories, mapKpCreators, mapKpProducts } from './lib/kpCatalogue';

const categories = ['All work', 'Art & prints', 'Fashion', 'Home & living', 'Digital', 'Accessories'];
type CatalogueCategory = { id: string; name: string; slug: string };
type CatalogueProduct = { id: string; creator_id: string; category_id: string | null; name: string; slug: string; description: string; product_type: 'physical' | 'digital'; currency: string; base_price_minor: number; image_url?: string | null };

export default function App() {
  const [query, setQuery] = useState('');
  const [activeCategory, setActiveCategory] = useState('All work');
  const [cartCount, setCartCount] = useState(0);
  const [savedProductIds, setSavedProductIds] = useState<string[]>([]);
  const [catalogueProducts, setCatalogueProducts] = useState<CatalogueProduct[]>([]);
  const [selectedProduct, setSelectedProduct] = useState<CatalogueProduct | null>(null);
  const [catalogueCategories, setCatalogueCategories] = useState<CatalogueCategory[]>([]);
  const [creatorNames, setCreatorNames] = useState<Record<string, string>>({});
  const [creatorProfiles, setCreatorProfiles] = useState<PublicCreator[]>([]);
  const [selectedCreatorSlug, setSelectedCreatorSlug] = useState(() => typeof window !== 'undefined' && window.location.hash.startsWith('#creator/') ? window.location.hash.slice('#creator/'.length) : '');
  const [currentPage, setCurrentPage] = useState(() => typeof window !== 'undefined' ? window.location.hash.replace(/^#/, '') : 'top');
  const [catalogueLoading, setCatalogueLoading] = useState(Boolean(supabase));
  const [authMode, setAuthMode] = useState<'signin' | 'signup'>('signup');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [authenticated, setAuthenticated] = useState(false);
  const [applicationName, setApplicationName] = useState('');
  const [handle, setHandle] = useState('');
  const [about, setAbout] = useState('');
  const [portfolio, setPortfolio] = useState('');
  const [feedback, setFeedback] = useState('');
  const [busy, setBusy] = useState(false);
  const hasSupabaseConfig = Boolean(supabase);
  const searchLabel = useMemo(() => query.trim() ? `Search results for “${query.trim()}”` : 'Made by creators, found in one place', [query]);
  const selectedCreator = creatorProfiles.find(creator => creator.slug === selectedCreatorSlug) ?? null;
  const spotlightCreator = creatorProfiles.find(creator => catalogueProducts.some(product => product.creator_id === creator.user_id)) ?? creatorProfiles[0];
  const selectedCreatorProducts = useMemo(() => selectedCreator ? catalogueProducts.filter(product => product.creator_id === selectedCreator.user_id) : [], [catalogueProducts, selectedCreator]);
  const visibleProducts = useMemo(() => catalogueProducts.filter(product => {
    const creator = creatorNames[product.creator_id] ?? '';
    const term = query.trim().toLowerCase();
    const matchesSearch = !term || `${product.name} ${product.description} ${creator}`.toLowerCase().includes(term);
    const categoryName = catalogueCategories.find(category => category.id === product.category_id)?.name;
    const matchesCategory = activeCategory === 'All work' || categoryName === activeCategory || (activeCategory === 'Digital' && product.product_type === 'digital');
    return matchesSearch && matchesCategory;
  }), [catalogueProducts, creatorNames, catalogueCategories, query, activeCategory]);

  useEffect(() => {
    const syncCreatorRoute = () => { setSelectedCreatorSlug(window.location.hash.startsWith('#creator/') ? window.location.hash.slice('#creator/'.length) : ''); setCurrentPage(window.location.hash.replace(/^#/, '') || 'top'); };
    window.addEventListener('hashchange', syncCreatorRoute);
    return () => window.removeEventListener('hashchange', syncCreatorRoute);
  }, []);

  useEffect(() => {
    if (!supabase) { setCatalogueLoading(false); return; }
    let cancelled = false;
    async function loadPublicCatalogue() {
      const [
        { data: products, error: productsError },
        { data: categoryRows, error: categoriesError },
        { data: creatorRows, error: creatorsError },
      ] = await Promise.all([
        supabase!.from('products').select('id,creator_id,category_id,name,slug,description,product_type,currency,base_price_minor,product_media(storage_path,is_primary,sort_order)').eq('status', 'published').order('published_at', { ascending: false }).limit(60),
        supabase!.from('categories').select('id,name,slug').eq('is_active', true).order('sort_order', { ascending: true }),
        supabase!.from('creator_profiles').select('user_id,slug,display_name,bio,avatar_path,cover_path').order('display_name', { ascending: true }),
      ]);
      if (cancelled) return;
      if (productsError || categoriesError || creatorsError) {
        setFeedback('The marketplace catalogue could not be loaded. Please refresh shortly.');
        setCatalogueLoading(false);
        return;
      }
      try {
        const productRows = mapKpProducts((products ?? []).map(product => {
          const mediaRows = Array.isArray(product.product_media) ? product.product_media : [];
          const primaryMedia = [...mediaRows].sort((a, b) =>
            Number(b.is_primary) - Number(a.is_primary) || a.sort_order - b.sort_order
          )[0];
          const imageUrl = primaryMedia?.storage_path
            ? supabase!.storage.from('kp-product-media-public').getPublicUrl(primaryMedia.storage_path).data.publicUrl
            : null;
          return { ...product, image_url: imageUrl };
        }));
        const creators = mapKpCreators(creatorRows ?? []);
        setCatalogueProducts(productRows);
        setCatalogueCategories(mapKpCategories(categoryRows ?? []));
        setCreatorProfiles(creators);
        setCreatorNames(Object.fromEntries(creators.map(creator => [creator.user_id, creator.display_name])));
      } catch {
        setFeedback('Some catalogue prices need review before they can be displayed.');
      }
      if (!cancelled) setCatalogueLoading(false);
    }
    void loadPublicCatalogue();
    return () => { cancelled = true; };
  }, []);

  useEffect(() => {
    if (!supabase || !authenticated) { setSavedProductIds([]); return; }
    let cancelled = false;
    async function loadSavedProducts() {
      const { data: userData } = await supabase!.auth.getUser();
      if (!userData.user) return;
      const { data } = await supabase!.from('member_saved_products').select('product_id').eq('user_id', userData.user.id);
      if (!cancelled) setSavedProductIds((data ?? []).map(row => row.product_id));
    }
    void loadSavedProducts();
    return () => { cancelled = true; };
  }, [authenticated]);

  useEffect(() => {
    if (!supabase) return;
    supabase.auth.getSession().then(({ data }) => setAuthenticated(Boolean(data.session)));
    const { data: listener } = supabase.auth.onAuthStateChange((_event, session) => {
      setAuthenticated(Boolean(session));
      window.dispatchEvent(new Event('kp-cart-updated'));
    });
    return () => listener.subscription.unsubscribe();
  }, []);

  async function handleSignOut() {
    if (!supabase) return;
    const { error } = await supabase.auth.signOut();
    if (error) {
      setFeedback(`Could not sign out: ${error.message}`);
      return;
    }
    setAuthenticated(false);
    setSavedProductIds([]);
    setFeedback('You have been signed out.');
  }

  async function handleAuth(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase) { setFeedback('Connect the Supabase project using local environment variables before signing in.'); return; }
    setBusy(true); setFeedback('');
    const result = authMode === 'signin'
      ? await supabase.auth.signInWithPassword({ email, password })
      : await supabase.auth.signUp({ email, password });
    setBusy(false);
    if (result.error) { setFeedback(result.error.message); return; }
    if (authMode === 'signup' && !result.data.session) {
      setFeedback('Check your email to confirm your account, then sign in to submit your creator application.');
    } else {
      setAuthenticated(Boolean(result.data.session));
      setFeedback(authMode === 'signup' ? 'Account created. You can now submit your creator application.' : 'You are signed in.');
    }
  }

  async function toggleSavedProduct(productId: string) {
    if (!supabase || !authenticated) { setFeedback('Sign in to save products to your member shortlist.'); return; }
    const { data: userData } = await supabase.auth.getUser();
    if (!userData.user) { setFeedback('Sign in to save products.'); return; }
    if (savedProductIds.includes(productId)) {
      const { error } = await supabase.from('member_saved_products').delete()
        .eq('user_id', userData.user.id).eq('product_id', productId);
      if (error) { setFeedback(error.message); return; }
      setSavedProductIds(ids => ids.filter(id => id !== productId));
    } else {
      const { error } = await supabase.from('member_saved_products').insert({ user_id: userData.user.id, product_id: productId });
      if (error) { setFeedback(error.message); return; }
      setSavedProductIds(ids => [...ids, productId]);
    }
  }

  async function submitApplication(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase) { setFeedback('Connect the Supabase project before submitting an application.'); return; }
    setBusy(true); setFeedback('');
    const { data: userData, error: userError } = await supabase.auth.getUser();
    if (userError || !userData.user) {
      setBusy(false); setFeedback('Please sign in before submitting your creator application.'); return;
    }
    const { error } = await supabase.from('creator_applications').insert({
      user_id: userData.user.id,
      display_name: applicationName.trim(),
      requested_handle: handle.trim().toLowerCase(),
      about: about.trim(),
      portfolio_url: portfolio.trim() || null,
    });
    setBusy(false);
    setFeedback(error ? (error.code === '23505' ? 'You already have a pending application.' : error.message) : 'Application submitted. The KREATIVE POD team will review it.');
  }

  return (
    <div className="app-shell">
      <div className="announcement">A marketplace built around independent creativity</div>
      <header className="site-header">
        <a className="wordmark" href="#top" aria-label="KREATIVE POD home">KREATIVE<span>POD</span></a>
        <nav className="main-nav" aria-label="Main navigation">
          <a href="#discover">Discover</a><a href="#creators">Creators</a><a href="#how-it-works">How it works</a>
        </nav>
        <div className="header-actions">
          {authenticated
            ? <><a className="sign-in" href="#account">Account</a><a className="sign-in" href="#studio">Creator Studio</a><a className="sign-in" href="#provider">Provider Desk</a><button className="sign-in sign-out-header" type="button" onClick={() => void handleSignOut()}>Sign out</button></>
            : <a className="sign-in" href="#account">Sign in</a>}
          <a className="cart-button" href="#cart" aria-label={`Shopping cart with ${cartCount} items`}>Bag <span>{cartCount}</span></a>
        </div>
      </header>

      <main id="top">
        {!['account', 'studio', 'provider'].includes(currentPage) && <>
        <section className="hero">
          <div className="hero-copy">
            <p className="eyebrow">MADE BY PEOPLE WITH IDEAS</p>
            <h1>Good things<br /><em>come from</em> creators.</h1>
            <p className="hero-description">Discover original products, thoughtful designs and digital finds from independent creators — all in one place.</p>
            <a className="primary-button" href="#discover">Explore the marketplace <span aria-hidden="true">↗</span></a>
            <div className="hero-footnote"><span className="dot" /> One shared marketplace. A world of creativity.</div>
          </div>
          <div className="hero-art product-collage" aria-label="Featured products from KREATIVE POD creators">{catalogueProducts.filter(product => product.image_url).slice(0, 4).map((product, index) => <a className={'hero-product hero-product-' + (index + 1)} href="#discover" key={product.id} onClick={() => setSelectedProduct(product)}><img src={product.image_url!} alt={product.name} /><span>{product.name}</span></a>)}{catalogueProducts.filter(product => product.image_url).length === 0 && <div className="hero-collage-empty">New work from independent creators, coming into view.</div>}</div>
        </section>

        <section className="trust-strip" aria-label="Marketplace benefits"><span>Independent creators</span><i /><span>Physical & digital goods</span><i /><span>One shared marketplace</span></section>

        <section className="discover-section" id="discover">
          <div className="section-heading"><div><p className="eyebrow">FRESH FROM THE COMMUNITY</p><h2>New from <em>our creators.</em></h2></div><p>Original work, made by independent people with something to share.</p></div>
          <label className="search-box"><span aria-hidden="true">⌕</span><input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search products, creators and ideas" aria-label="Search marketplace" /><kbd>SEARCH</kbd></label>
          
          {catalogueLoading ? <div className="catalogue-empty"><div className="empty-mark">✳</div><p className="eyebrow">THE MARKETPLACE</p><h3>Finding good things…</h3><p>Loading published products from the shared catalogue.</p></div> : visibleProducts.length > 0 ? <div className="marketplace-grid">{visibleProducts.map(product => <ProductCard key={product.id} product={product} creatorName={creatorNames[product.creator_id] ?? 'Independent creator'} creatorSlug={creatorProfiles.find(creator => creator.user_id === product.creator_id)?.slug} isSaved={savedProductIds.includes(product.id)} onOpen={() => setSelectedProduct(product)} onToggleSaved={() => void toggleSavedProduct(product.id)} />)}</div> : <div className="catalogue-empty"><div className="empty-mark">✳</div><p className="eyebrow">A FRESH CANVAS</p><h3>{searchLabel}</h3><p>{catalogueProducts.length ? 'No published products match this search or category yet.' : 'The shared catalogue is ready for approved creators. Products will appear here once they are published.'}</p><span className="status-note">{activeCategory} · {catalogueProducts.length} published products</span></div>}
        </section>
        <section className="category-section"><div className="section-heading"><div><p className="eyebrow">FIND YOUR KIND OF THING</p><h2>Explore by <em>category.</em></h2></div></div><div className="category-row" aria-label="Filter by category">{categories.map(category => <button key={category} className={activeCategory === category ? 'category-chip active' : 'category-chip'} onClick={() => { setActiveCategory(category); window.location.hash = 'discover'; }}>{category}</button>)}</div></section>

        {selectedProduct && <div className="product-dialog-backdrop" onClick={() => setSelectedProduct(null)}><section className="product-dialog" role="dialog" aria-modal="true" aria-labelledby="product-dialog-title" onClick={event => event.stopPropagation()}><button className="product-dialog-close" type="button" aria-label="Close product details" onClick={() => setSelectedProduct(null)}>×</button>{selectedProduct.image_url && <img className="product-dialog-image" src={selectedProduct.image_url} alt={selectedProduct.name} />}<p className="eyebrow">CREATIVE GOODS</p><p className="marketplace-creator">{creatorNames[selectedProduct.creator_id] ?? 'Independent creator'}</p><h2 id="product-dialog-title">{selectedProduct.name}</h2><p>{selectedProduct.description || 'Thoughtfully made by an independent creator.'}</p><div className="product-dialog-meta"><strong>{selectedProduct.currency} {(selectedProduct.base_price_minor / 100).toFixed(2)}</strong><span>{selectedProduct.product_type === 'digital' ? 'Digital product' : 'Physical product'}</span></div><div className="product-dialog-cart"><AddToCartButton productId={selectedProduct.id} /></div>
          <p className="product-dialog-note">Adding to your bag does not place an order or take payment. Checkout options are shown in your bag.</p><a className="ask-creator-dialog-link" href={"#creator/" + (creatorProfiles.find(creator => creator.user_id === selectedProduct.creator_id)?.slug ?? "")}>Ask the creator ↗</a><button className="primary-button" type="button" onClick={() => setSelectedProduct(null)}>Back to marketplace</button></section></div>}

        <section className="creator-spotlight-section" id="creator-spotlight">
          {spotlightCreator && <div className="creator-spotlight">
            <div className="creator-spotlight-cover">{spotlightCreator.cover_path && supabase ? <img src={supabase.storage.from('kp-creator-avatars').getPublicUrl(spotlightCreator.cover_path).data.publicUrl} alt="" /> : <span>Meet the maker</span>}</div>
            <div className="creator-spotlight-copy">
              <p className="eyebrow">CREATOR SPOTLIGHT</p><h2>{spotlightCreator.display_name}</h2>
              <p>{spotlightCreator.bio || 'A little story behind the work.'}</p>
              <a className="text-link" href={`#creator/${spotlightCreator.slug}`}>Meet this creator ↗</a>
              <div className="spotlight-products">{catalogueProducts.filter(product => product.creator_id === spotlightCreator.user_id).slice(0,3).map(product => <button key={product.id} type="button" onClick={() => setSelectedProduct(product)}>{product.image_url ? <img src={product.image_url} alt={product.name} /> : <span className="product-thumb-empty">Photo coming soon</span>}<span>{product.name}</span><strong>{product.currency} {(product.base_price_minor / 100).toFixed(2)}</strong></button>)}</div>
            </div>
          </div>}
        </section>



<section className="how-section" id="how-it-works"><p className="eyebrow">SIMPLE BY DESIGN</p><div className="how-grid"><div><span>01</span><h3>Discover</h3><p>Explore one shared collection of independent creativity.</p></div><div><span>02</span><h3>Choose</h3><p>Find physical and digital products from creators you love.</p></div><div><span>03</span><h3>Checkout together</h3><p>A single marketplace checkout is planned. Ordering is not yet available.</p></div></div></section>

        <section className="creator-callout" id="creator-invitation">
          <div><p className="eyebrow">YOUR WORK BELONGS HERE</p><h2>Have something<br /><em>to share?</em></h2></div>
          <div className="creator-callout-copy"><p>Build your presence inside one connected marketplace. Manage your products, orders and performance from your own creator workspace.</p><a href="#account" className="text-link">Become a creator <span>↗</span></a></div>
        </section>

        <section className="creator-directory-section" id="creators">
          {selectedCreator ? <CreatorProfilePage creator={selectedCreator} products={selectedCreatorProducts} onBack={() => { window.location.hash = 'creators'; }} onOpenProduct={(product) => setSelectedProduct(catalogueProducts.find(row => row.id === product.id) ?? null)} /> : <CreatorDirectory creators={creatorProfiles} />}
        </section>



        <CartPanel onCountChange={setCartCount} />
        </>}

        {currentPage === 'account' && <section className="creator-access-section" id="account">
          <div className="section-heading"><div><p className="eyebrow">YOUR ACCOUNT</p><h2>{authenticated ? <>Your <em>account.</em></> : <>Welcome to <em>KREATIVE POD.</em></>}</h2></div><p>{authenticated ? 'Manage your member details and creator application.' : 'Sign in to manage your saved products, or create an account to join the community.'}</p></div>
          <div className="creator-access-grid">
            {!authenticated && <form className="access-card" onSubmit={handleAuth}>
              <p className="eyebrow">{authMode === 'signup' ? 'NEW TO KREATIVE POD' : 'WELCOME BACK'}</p>
              <h3>{authMode === 'signup' ? 'Create your account' : 'Sign in to continue'}</h3>
              <label>Email address<input type="email" value={email} onChange={e => setEmail(e.target.value)} autoComplete="email" required /></label>
              <label>Password<input type="password" value={password} onChange={e => setPassword(e.target.value)} minLength={8} autoComplete={authMode === 'signup' ? 'new-password' : 'current-password'} required /></label>
              <button className="primary-button" type="submit" disabled={busy || !hasSupabaseConfig}>{busy ? 'Please wait…' : authMode === 'signup' ? 'Create account' : 'Sign in'}</button>
              <button className="mode-switch" type="button" onClick={() => { setAuthMode(authMode === 'signup' ? 'signin' : 'signup'); setFeedback(''); }}>{authMode === 'signup' ? 'Already registered? Sign in' : 'Need an account? Create one'}</button>
              <p className="auth-state">{hasSupabaseConfig ? 'Secure email and password authentication' : 'Account registration and sign-in are not yet available.'}</p>
            </form>}
            <form className="access-card application-card" id="creator-application" onSubmit={submitApplication}>
              <p className="eyebrow">CREATOR APPLICATION</p><h3>Tell us what you create.</h3>
              <label>Creator / brand name<input value={applicationName} onChange={e => setApplicationName(e.target.value)} minLength={1} maxLength={80} required /></label>
              <label>Preferred profile handle<input value={handle} onChange={e => setHandle(e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, '-'))} pattern="[a-z0-9]+(-[a-z0-9]+)*" maxLength={60} placeholder="your-creative-name" required /></label>
              <label>About your work<textarea value={about} onChange={e => setAbout(e.target.value)} minLength={20} maxLength={1200} rows={4} required placeholder="What do you make, and what should customers know?" /></label>
              <label>Portfolio link <span className="optional">(optional)</span><input type="url" value={portfolio} onChange={e => setPortfolio(e.target.value)} placeholder="https://" /></label>
              <button className="primary-button" type="submit" disabled={busy || !authenticated || !hasSupabaseConfig}>{busy ? 'Submitting…' : 'Submit creator application'}</button>
              {!authenticated && <p className="auth-state">Create an account or sign in before submitting.</p>}
            </form>
          </div>
          {feedback && <p className="form-feedback" role="status">{feedback}</p>}
        </section>}
        {authenticated && currentPage === 'account' && <section className="member-page"><MemberExperience /></section>}
        {authenticated && currentPage === 'studio' && <CreatorPortal />}
        {authenticated && currentPage === 'provider' && <ProviderPortal />}
      </main>

      <footer className="site-footer"><a className="wordmark" href="#top">KREATIVE<span>POD</span></a><p>One marketplace. More ways to create.</p><small>© {new Date().getFullYear()} KREATIVE POD</small></footer>

    </div>
  );
}
