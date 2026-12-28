import { describe, expect, it } from 'vitest';
import {
  isCreatorOwner,
  kesToMinorUnits,
  mapHostedCreator,
  mapHostedCreatorApplication,
  mapHostedCreatorProduct,
  mapHostedProductVariants,
} from './kpCreatorPortal';

describe('hosted creator portal adapters', () => {
  it('converts whole KES prices to minor units without floating-point ambiguity', () => {
    expect(kesToMinorUnits(1250)).toBe(125000);
    expect(kesToMinorUnits('0')).toBe(0);
    expect(() => kesToMinorUnits('12.50')).toThrow();
    expect(() => kesToMinorUnits('-1')).toThrow();
  });

  it('maps the actual hosted creator and application columns', () => {
    expect(mapHostedCreator({
      id: 'c1', slug: 'studio-one', display_name: 'Studio One', bio: null,
      status: 'active', created_at: '2026-12-28T00:00:00Z', updated_at: '2026-12-28T00:00:00Z',
    })).toEqual({ creatorId: 'c1', slug: 'studio-one', displayName: 'Studio One', bio: '', status: 'active' });
    expect(mapHostedCreatorApplication({
      id: 'a1', applicant_user_id: 'u1', display_name: 'Maker', business_name: null,
      category: 'apparel', bio: 'Handmade', public_link: null, location_label: 'Meru',
      status: 'submitted', reviewer_user_id: null, reviewed_at: null,
      created_at: '2026-12-28T00:00:00Z',
    }).submittedAt).toBe('2026-12-28T00:00:00Z');
  });

  it('maps hosted kp_products fields and keeps creator record ownership', () => {
    expect(mapHostedCreatorProduct({
      id: 'p1', creator_id: 'creator-1', category_id: 'cat-1',
      title: 'Printed tee', slug: 'printed-tee', description: 'Cotton',
      price_kes: 950, status: 'draft', condition: 'new',
      created_at: '2026-12-28T00:00:00Z',
    })).toEqual({
      id: 'p1', creatorId: 'creator-1', categoryId: 'cat-1',
      name: 'Printed tee', slug: 'printed-tee', description: 'Cotton',
      status: 'draft', currency: 'KES', basePriceMinor: 95000,
      createdAt: '2026-12-28T00:00:00Z',
    });
  });

  it('joins variant stock by variant_id and never substitutes a generic inventory table', () => {
    const rows = mapHostedProductVariants([{
      id: 'v1', product_id: 'p1', creator_id: 'creator-1', sku: 'TEE-M',
      size_label: 'M', color_label: 'Black', attributes: {},
      price_override_kes: 1000,
    }], [{ variant_id: 'v1', quantity_on_hand: 8, quantity_reserved: 2 }], 950);
    expect(rows[0]).toMatchObject({
      id: 'v1', productId: 'p1', name: 'M / Black',
      priceMinor: 100000, quantityOnHand: 8, quantityReserved: 2,
    });
  });

  it('requires an active owner membership for the matching creator and user', () => {
    const members = [
      { creator_id: 'c1', user_id: 'u1', membership_role: 'owner', status: 'active' },
      { creator_id: 'c1', user_id: 'u2', membership_role: 'manager', status: 'active' },
    ];
    expect(isCreatorOwner(members, 'c1', 'u1')).toBe(true);
    expect(isCreatorOwner(members, 'c1', 'u2')).toBe(false);
    expect(isCreatorOwner(members, 'c2', 'u1')).toBe(false);
  });
});
