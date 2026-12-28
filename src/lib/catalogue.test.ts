import { describe, expect, it } from 'vitest';
import { mapKpCategories, mapKpCreators, mapKpProducts } from './catalogue';

describe('Timau production kp_* catalogue adapter', () => {
  it('maps production categories', () => {
    expect(mapKpCategories([{ id: 'cat-1', name: 'Fashion', slug: 'fashion' }])).toEqual([
      { id: 'cat-1', name: 'Fashion', slug: 'fashion' },
    ]);
  });

  it('uses kp_creators.id as the creator key referenced by kp_products.creator_id', () => {
    expect(mapKpCreators([{
      id: 'creator-1', slug: 'timau-sports', display_name: 'Timau Sports', bio: null,
    }])).toEqual([{
      user_id: 'creator-1', slug: 'timau-sports', display_name: 'Timau Sports',
      bio: '', avatar_path: null, cover_path: null,
    }]);
  });

  it('converts hosted whole-KES price_kes into the UI minor-unit representation', () => {
    expect(mapKpProducts([{
      id: 'product-1', creator_id: 'creator-1', category_id: null,
      title: 'Printed tee', slug: 'printed-tee', description: '',
      price_kes: '1250',
    }])).toEqual([{
      id: 'product-1', creator_id: 'creator-1', category_id: null,
      name: 'Printed tee', slug: 'printed-tee', description: '',
      product_type: 'physical', currency: 'KES', base_price_minor: 125000,
      image_url: null,
    }]);
  });

  it('rejects fractional, negative and unsafe hosted KES prices', () => {
    for (const invalid of ['NaN', '12.5', '-1', Number.MAX_SAFE_INTEGER]) {
      expect(() => mapKpProducts([{
        id: 'product-1', creator_id: 'creator-1', category_id: null,
        title: 'Broken price', slug: 'broken-price', description: '',
        price_kes: invalid,
      }])).toThrow('Invalid whole-KES product price');
    }
  });
});
