import ProductCard, { type MarketplaceProduct } from './ProductCard';
import { supabase } from './lib/supabase';

export type PublicCreator = {
  user_id: string;
  slug: string;
  display_name: string;
  bio: string;
  avatar_path: string | null;
  cover_path?: string | null;
};

type DirectoryProps = { creators: PublicCreator[] };

function CreatorAvatar({ creator, large = false }: { creator: PublicCreator; large?: boolean }) {
  const url = creator.avatar_path && supabase
    ? supabase.storage.from('kp-creator-profile-media').getPublicUrl(creator.avatar_path).data.publicUrl
    : null;
  const className = large ? 'creator-avatar creator-avatar-large' : 'creator-avatar';
  return url
    ? <img className={className} src={url} alt={`${creator.display_name} profile`} loading="lazy" />
    : <div className={className} aria-hidden="true">{creator.display_name.slice(0, 1).toUpperCase()}</div>;
}

type ProfileProps = {
  creator: PublicCreator;
  products: (MarketplaceProduct & { creator_id: string })[];
  onBack: () => void;
  onOpenProduct: (product: MarketplaceProduct & { creator_id: string }) => void;
};

export default function CreatorDirectory({ creators }: DirectoryProps) {
  return <div className="creator-directory-inner">
    <div className="section-heading"><div><p className="eyebrow">THE PEOPLE BEHIND THE WORK</p><h2>Meet the <em>creators.</em></h2></div><p>Discover independent makers and explore everything they have published in one shared marketplace.</p></div>
    {creators.length ? <div className="creator-directory-grid">{creators.map(creator =>
      <article className="creator-directory-card" key={creator.user_id}>
        <CreatorAvatar creator={creator} />
        <div><p className="eyebrow">INDEPENDENT CREATOR</p><h3>{creator.display_name}</h3><p>{creator.bio || 'Discover original work from this independent creator.'}</p><a className="text-link" href={`#creator/${creator.slug}`}>View profile <span aria-hidden="true">↗</span></a></div>
      </article>
    )}</div> : <div className="catalogue-empty"><p className="eyebrow">CREATOR DIRECTORY</p><h3>New voices are on the way.</h3><p>Approved creators will appear here when their public profiles are available.</p></div>}
  </div>;
}

export function CreatorProfilePage({ creator, products, onBack, onOpenProduct }: ProfileProps) {
  return <div className="creator-profile-page">
    <a className="creator-back-link" href="#creators" onClick={onBack}>← Back to creators</a>
    <div className="creator-profile-cover">{creator.cover_path && supabase ? <img src={supabase.storage.from('kp-creator-profile-media').getPublicUrl(creator.cover_path).data.publicUrl} alt="" /> : null}</div>
    <div className="creator-profile-heading">
      <CreatorAvatar creator={creator} large />
      <div><p className="eyebrow">CREATOR PROFILE</p><h2>{creator.display_name}</h2><p>{creator.bio || 'An independent creator in the KREATIVE POD marketplace.'}</p></div>
    </div>
    <div className="creator-profile-story"><p>{creator.bio || 'An independent creator sharing original work with the KREATIVE POD community.'}</p></div>
    {products.length > 0 && <div className="creator-profile-thumbnails" aria-label="Selected creator products">{products.slice(0,3).map(product => <button key={product.id} type="button" onClick={() => onOpenProduct(product)}>{product.image_url ? <img src={product.image_url} alt={product.name} /> : <span className="product-thumb-empty">Photo coming soon</span>}<span>{product.name}</span><strong>{product.currency} {(product.base_price_minor / 100).toFixed(2)}</strong></button>)}</div>}
    <div className="section-heading creator-products-heading"><div><p className="eyebrow">PUBLISHED WORK</p><h3>Made by <em>{creator.display_name}.</em></h3></div><p>{products.length} published {products.length === 1 ? 'product' : 'products'}</p></div>
    {products.length ? <div className="marketplace-grid">{products.map(product => <ProductCard key={product.id} product={product} creatorName={creator.display_name} creatorSlug={creator.slug} isSaved={false} onOpen={() => onOpenProduct(product)} onToggleSaved={() => undefined} />)}</div> : <div className="catalogue-empty"><h3>New work is on the way.</h3><p>This creator has no published products yet.</p></div>}
  </div>;
}
