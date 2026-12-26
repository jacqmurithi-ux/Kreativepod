import { useState, type KeyboardEvent } from 'react';

export type MarketplaceProduct = {
  id: string;
  name: string;
  description: string;
  product_type: 'physical' | 'digital';
  currency: string;
  base_price_minor: number;
  image_url?: string | null;
};

type ProductCardProps = {
  product: MarketplaceProduct;
  creatorName: string;
  creatorSlug?: string;
  isSaved: boolean;
  onOpen: () => void;
  onToggleSaved: () => void;
};

export default function ProductCard({ product, creatorName, creatorSlug, isSaved, onOpen, onToggleSaved }: ProductCardProps) {
  const [imageFailed, setImageFailed] = useState(false);
  function handleKeyDown(event: KeyboardEvent<HTMLElement>) {
    if (event.target === event.currentTarget && (event.key === 'Enter' || event.key === ' ')) {
      event.preventDefault();
      onOpen();
    }
  }

  return <article className="marketplace-card" role="button" tabIndex={0} aria-label={`View ${product.name}`} onClick={onOpen} onKeyDown={handleKeyDown}>
    <div className="marketplace-card-art">
      {product.image_url && !imageFailed
        ? <img src={product.image_url} alt={product.name} loading="lazy" onError={() => setImageFailed(true)} />
        : <div className="product-image-unavailable" role="img" aria-label="Product photo unavailable">Photo temporarily unavailable</div>}
      <span className="product-type-tag">{product.product_type === 'digital' ? 'Digital' : 'Physical'}</span>
    </div>
    <div className="marketplace-card-copy">
      <p className="marketplace-creator">{creatorName}</p>
      <h3>{product.name}</h3>
      <p className="marketplace-description">{product.description || 'Thoughtfully made by an independent creator.'}</p>
      <div className="marketplace-card-foot">
        <strong>{product.currency} {(product.base_price_minor / 100).toFixed(2)}</strong>
        <button className="save-product-button" type="button" aria-pressed={isSaved} onClick={event => { event.stopPropagation(); onToggleSaved(); }}>{isSaved ? 'Saved ♥' : '♡ Save'}</button>
      </div>
      <div className="product-card-links"><button className="product-details-link" type="button" onClick={event => { event.stopPropagation(); onOpen(); }}>View product ↗</button>{creatorSlug && <a className="ask-creator-link" href={`#creator/${creatorSlug}`} onClick={event => event.stopPropagation()}>Ask the creator</a>}</div>
    </div>
  </article>;
}
