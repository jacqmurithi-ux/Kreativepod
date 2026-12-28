import { describe, expect, it } from 'vitest';
import { mapKpCategories, mapKpCreators, mapKpProducts } from './kpCatalogue';

describe('canonical KREATIVE POD catalogue adapter', () => {
  it('maps canonical categories without changing identifiers', () => {
    expect(mapKpCategories([{ id: 'cat-1', name: 'Fashion', slug: 'fashion' }])).toEqual([
      { id: 'cat-1', name: 'Fashion', slug: 'fashion' },
    ]);
  });

  it('maps creator_profiles using the auth user identity and public media paths', () => {
    expect(mapKpCreators([{
      user_id: 'user-1', slug: 'timau-sports', display_name: 'Timau Sports',
      bio: null, avatar_path: 'user-1/avatar.jpg', cover_path: 'user-1/cover.jpg',
    }])).toEqual([{
      user_id: 'user-1', slug: 'timau-sports', display_name: 'Timau Sports',
      bio: '', avatar_path: 'user-1/avatar.jpg', cover_path: 'user-1/cover.jpg',
    }]);
  });

  it('preserves canonical product type, currency and integer minor-unit price', () => {
    expect(mapKpProducts([{
      id: 'product-1', creator_id: 'user-1', category_id: null,
      name: 'Printed tee', slug: 'printed-tee', description: null,
      product_type: 'physical', currency: 'KES', base_price_minor: '125000',
    }])).toEqual([{
      id: 'product-1', creator_id: 'user-1', category_id: null,
      name: 'Printed tee', slug: 'printed-tee', description: '',
      product_type: 'physical', currency: 'KES', base_price_minor: 125000,
      image_url: null,
    }]);
  });

  it('rejects unsafe or fractional minor-unit prices', () => {
    for (const invalid of ['NaN', '12.5', '-1', Number.MAX_SAFE_INTEGER + 1]) {
      expect(() => mapKpProducts([{
        id: 'product-1', creator_id: 'user-1', category_id: null,
        name: 'Broken price', slug: 'broken-price', description: null,
        product_type: 'physical', currency: 'KES', base_price_minor: invalid,
      }])).toThrow('Invalid minor-unit product price');
    }
  });
});
