import type { KeyboardEvent } from 'react';

export type MarketplaceProduct = {
  id: string;
  name: string;
  description: string;
  product_type: 'physical' | 'digital';
  currency: string;
  base_price_minor: number;
};

type ProductCardProps = {
  product: MarketplaceProduct;
  creatorName: string;
  isSaved: boolean;
  onOpen: () => void;
  onToggleSaved: () => void;
};

export default function ProductCard({ product, creatorName, isSaved, onOpen, onToggleSaved }: ProductCardProps) {
  function handleKeyDown(event: KeyboardEvent<HTMLElement>) {
    if (event.target === event.currentTarget && (event.key === 'Enter' || event.key === ' ')) {
      event.preventDefault();
      onOpen();
    }
  }

  return <article className="marketplace-card" role="button" tabIndex={0} aria-label={`View ${product.name}`} onClick={onOpen} onKeyDown={handleKeyDown}>
    <div className="marketplace-card-art"><span>{product.product_type === 'digital' ? 'DIGITAL FIND' : 'CREATIVE GOODS'}</span><strong>{product.name.slice(0, 1).toUpperCase()}</strong></div>
    <div className="marketplace-card-copy"><p className="marketplace-creator">{creatorName}</p><h3>{product.name}</h3><p className="marketplace-description">{product.description || 'Thoughtfully made by an independent creator.'}</p>
      <div className="marketplace-card-foot"><strong>{product.currency} {(product.base_price_minor / 100).toFixed(2)}</strong><span>{product.product_type === 'digital' ? 'Digital' : 'Physical'}</span><button className="save-product-button" type="button" aria-pressed={isSaved} onClick={event => { event.stopPropagation(); onToggleSaved(); }}>{isSaved ? 'Saved ♥' : '♡ Save'}</button></div>
      <button className="product-details-link" type="button" onClick={event => { event.stopPropagation(); onOpen(); }}>View product ↗</button>
    </div>
  </article>;
}
