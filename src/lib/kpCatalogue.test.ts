import { describe, expect, it } from 'vitest';
import { mapKpCategories, mapKpCreators, mapKpProducts } from './kpCatalogue';

describe('KREATIVE POD catalogue adapter', () => {
  it('maps the independent marketplace category records', () => {
    expect(mapKpCategories([{ id: 'cat-1', name: 'Fashion', slug: 'fashion' }])).toEqual([
      { id: 'cat-1', name: 'Fashion', slug: 'fashion' },
    ]);
  });

  it('maps creator_profiles without confusing creator IDs with another project', () => {
    expect(mapKpCreators([{
      user_id: 'creator-1', slug: 'maker-one', display_name: 'Maker One',
      bio: null, avatar_path: 'creator-1/avatar.webp', cover_path: 'creator-1/cover.webp',
    }])).toEqual([{
      user_id: 'creator-1', slug: 'maker-one', display_name: 'Maker One',
      bio: '', avatar_path: 'creator-1/avatar.webp', cover_path: 'creator-1/cover.webp',
    }]);
  });

  it('maps KREATIVE POD product prices, types and primary media without currency conversion', () => {
    expect(mapKpProducts([{
      id: 'product-1', creator_id: 'creator-1', category_id: 'cat-1',
      name: 'Printed tee', slug: 'printed-tee', description: null,
      product_type: 'physical', currency: 'KES', base_price_minor: '125000',
      image_url: 'https://example.test/public/tee.webp',
      product_media: [
        { storage_path: 'creator-1/product-1/secondary.webp', is_primary: false, sort_order: 0 },
        { storage_path: 'creator-1/product-1/primary.webp', is_primary: true, sort_order: 1 },
      ],
    }])).toEqual([{
      id: 'product-1', creator_id: 'creator-1', category_id: 'cat-1',
      name: 'Printed tee', slug: 'printed-tee', description: '',
      product_type: 'physical', currency: 'KES', base_price_minor: 125000,
      image_url: 'https://example.test/public/tee.webp',
    }]);
  });

  it('rejects invalid prices rather than displaying misleading totals', () => {
    expect(() => mapKpProducts([{
      id: 'product-1', creator_id: 'creator-1', category_id: null,
      name: 'Broken price', slug: 'broken-price', description: null,
      product_type: 'physical', currency: 'KES', base_price_minor: 'NaN',
    }])).toThrow('Invalid minor-unit product price');
  });
});
