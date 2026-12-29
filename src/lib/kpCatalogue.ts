export type LiveCategory = { id: string; name: string; slug: string };
export type LiveCreator = {
  user_id: string;
  slug: string;
  display_name: string;
  bio: string;
  avatar_path: string | null;
  cover_path: string | null;
};
export type LiveProduct = {
  id: string;
  creator_id: string;
  category_id: string | null;
  name: string;
  slug: string;
  description: string;
  product_type: 'physical' | 'digital';
  currency: string;
  base_price_minor: number;
  image_url: string | null;
};

type CategoryRow = { id: string; name: string; slug: string };
type CreatorRow = {
  user_id: string;
  slug: string;
  display_name: string;
  bio: string | null;
  avatar_path: string | null;
  cover_path: string | null;
};
type ProductMediaRow = { storage_path: string; is_primary: boolean; sort_order: number };
type ProductRow = {
  id: string;
  creator_id: string;
  category_id: string | null;
  name: string;
  slug: string;
  description: string | null;
  product_type: 'physical' | 'digital';
  currency: string;
  base_price_minor: number | string;
  image_url?: string | null;
  product_media?: ProductMediaRow[] | null;
};

function safeMinorUnits(value: number | string): number {
  const amount = Number(value);
  if (!Number.isSafeInteger(amount) || amount < 0) {
    throw new Error('Invalid minor-unit product price in KREATIVE POD catalogue.');
  }
  return amount;
}

export function mapKpCategories(rows: CategoryRow[]): LiveCategory[] {
  return rows.map(row => ({ id: row.id, name: row.name, slug: row.slug }));
}

export function mapKpCreators(rows: CreatorRow[]): LiveCreator[] {
  return rows.map(row => ({
    user_id: row.user_id,
    slug: row.slug,
    display_name: row.display_name,
    bio: row.bio ?? '',
    avatar_path: row.avatar_path ?? null,
    cover_path: row.cover_path ?? null,
  }));
}

/** Maps KREATIVE POD's own public.products and product_media relations. */
export function mapKpProducts(rows: ProductRow[]): LiveProduct[] {
  return rows.map(row => {
    const media = [...(row.product_media ?? [])].sort((a, b) =>
      Number(b.is_primary) - Number(a.is_primary) || a.sort_order - b.sort_order
    )[0];
    return {
      id: row.id,
      creator_id: row.creator_id,
      category_id: row.category_id,
      name: row.name,
      slug: row.slug,
      description: row.description ?? '',
      product_type: row.product_type,
      currency: row.currency,
      base_price_minor: safeMinorUnits(row.base_price_minor),
      image_url: row.image_url ?? null,
    };
  });
}
