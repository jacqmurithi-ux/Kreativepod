import { useMemo, useState } from 'react';

const categories = ['All work', 'Art & prints', 'Fashion', 'Home & living', 'Digital', 'Accessories'];

export default function App() {
  const [query, setQuery] = useState('');
  const [activeCategory, setActiveCategory] = useState('All work');
  const [cartCount] = useState(0);
  const hasSupabaseConfig = Boolean(import.meta.env.VITE_SUPABASE_URL && import.meta.env.VITE_SUPABASE_ANON_KEY);
  const searchLabel = useMemo(() => query.trim() ? `Search results for “${query.trim()}”` : 'Made by creators, found in one place', [query]);

  return (
    <div className="app-shell">
      <div className="announcement">A marketplace built around independent creativity</div>
      <header className="site-header">
        <a className="wordmark" href="#top" aria-label="KREATIVE POD home">KREATIVE<span>POD</span></a>
        <nav className="main-nav" aria-label="Main navigation">
          <a href="#discover">Discover</a>
          <a href="#creators">Creators</a>
          <a href="#how-it-works">How it works</a>
        </nav>
        <div className="header-actions">
          <a className="sign-in" href="#sign-in">Sign in</a>
          <a className="cart-button" href="#cart" aria-label={`Shopping cart with ${cartCount} items`}>Bag <span>{cartCount}</span></a>
        </div>
      </header>

      <main id="top">
        <section className="hero">
          <div className="hero-copy">
            <p className="eyebrow">ONE MARKETPLACE. MANY CREATIVE VOICES.</p>
            <h1>Good things<br /><em>come from</em> creators.</h1>
            <p className="hero-description">Discover original products, thoughtful designs and digital finds from independent creators — all in one place.</p>
            <a className="primary-button" href="#discover">Explore the marketplace <span aria-hidden="true">↗</span></a>
            <div className="hero-footnote"><span className="dot" /> One shared marketplace. A world of creativity.</div>
          </div>
          <div className="hero-art" aria-label="Abstract creative marketplace artwork" role="img">
            <div className="art-card art-card-one"><span>MAKE</span><strong>something<br />meaningful.</strong><small>CREATIVE GOODS / 001</small></div>
            <div className="art-card art-card-two"><span className="sun-shape" /><strong>Made<br />with intent.</strong></div>
            <div className="art-sticker">FIND YOUR<br />NEXT FAVOURITE</div>
            <div className="art-orbit" />
          </div>
        </section>

        <section className="trust-strip" aria-label="Marketplace benefits">
          <span>Independent creators</span><i />
          <span>Physical & digital goods</span><i />
          <span>One simple checkout</span>
        </section>

        <section className="discover-section" id="discover">
          <div className="section-heading">
            <div><p className="eyebrow">THE MARKETPLACE</p><h2>Find something <em>you love.</em></h2></div>
            <p>One catalogue, filled with work worth discovering.</p>
          </div>
          <label className="search-box">
            <span aria-hidden="true">⌕</span>
            <input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search products, creators and ideas" aria-label="Search marketplace" />
            <kbd>SEARCH</kbd>
          </label>
          <div className="category-row" aria-label="Filter by category">
            {categories.map((category) => <button key={category} className={activeCategory === category ? 'category-chip active' : 'category-chip'} onClick={() => setActiveCategory(category)}>{category}</button>)}
          </div>
          <div className="catalogue-empty">
            <div className="empty-mark">✳</div>
            <p className="eyebrow">A FRESH CANVAS</p>
            <h3>{searchLabel}</h3>
            <p>The shared catalogue is being prepared. Creator products will appear here as they are approved and published.</p>
            <span className="status-note">{activeCategory} · Catalogue setup in progress</span>
          </div>
        </section>

        <section className="creator-callout" id="creators">
          <div><p className="eyebrow">YOUR WORK BELONGS HERE</p><h2>Have something<br /><em>to share?</em></h2></div>
          <div className="creator-callout-copy"><p>Build your presence inside one connected marketplace. Manage your products, orders and performance from your own creator workspace.</p><a href="#creator-application" className="text-link">Become a creator <span>↗</span></a></div>
        </section>

        <section className="how-section" id="how-it-works">
          <p className="eyebrow">SIMPLE BY DESIGN</p>
          <div className="how-grid"><div><span>01</span><h3>Discover</h3><p>Explore one shared collection of independent creativity.</p></div><div><span>02</span><h3>Choose</h3><p>Find physical and digital products from creators you love.</p></div><div><span>03</span><h3>Checkout once</h3><p>One cart and one checkout for the whole marketplace.</p></div></div>
        </section>
      </main>

      <footer className="site-footer"><a className="wordmark" href="#top">KREATIVE<span>POD</span></a><p>One marketplace. More ways to create.</p><small>© {new Date().getFullYear()} KREATIVE POD</small></footer>
      {!hasSupabaseConfig && <div className="config-note" role="status">Development setup: add the public Supabase URL and anon key to your local environment to enable connected features.</div>}
    </div>
  );
}
