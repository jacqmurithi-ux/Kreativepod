import { describe, expect, it } from 'vitest';
import { mapKpCategories, mapKpCreators, mapKpProducts } from './kpCatalogue';

describe('hosted KREATIVE POD catalogue adapter', () => {
  it('maps hosted categories without changing their identifiers', () => {
    expect(mapKpCategories([{ id: 'cat-1', name: 'Fashion', slug: 'fashion' }])).toEqual([
      { id: 'cat-1', name: 'Fashion', slug: 'fashion' },
    ]);
  });

  it('maps creator primary keys to the marketplace profile identity', () => {
    expect(mapKpCreators([{
      id: 'creator-1', slug: 'timau-sports', display_name: 'Timau Sports', bio: null,
    }])).toEqual([{
      user_id: 'creator-1', slug: 'timau-sports', display_name: 'Timau Sports',
      bio: '', avatar_path: null, cover_path: null,
    }]);
  });

  it('maps KES whole-unit prices into the frontend minor-unit representation', () => {
    expect(mapKpProducts([{
      id: 'product-1', creator_id: 'creator-1', category_id: null,
      title: 'Printed tee', slug: 'printed-tee', description: null, price_kes: '1250',
    }])).toEqual([{
      id: 'product-1', creator_id: 'creator-1', category_id: null,
      name: 'Printed tee', slug: 'printed-tee', description: '',
      product_type: 'physical', currency: 'KES', base_price_minor: 125000,
      image_url: null,
    }]);
  });

  it('rejects invalid prices instead of rendering misleading amounts', () => {
    expect(() => mapKpProducts([{
      id: 'product-1', creator_id: 'creator-1', category_id: null,
      title: 'Broken price', slug: 'broken-price', description: null, price_kes: 'NaN',
    }])).toThrow('Invalid KES product price');
  });
});
