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
type CreatorProfileRow = {
  user_id: string;
  slug: string;
  display_name: string;
  bio: string | null;
  avatar_path: string | null;
  cover_path?: string | null;
};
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
};

function minorUnits(value: number | string): number {
  const amount = Number(value);
  if (!Number.isSafeInteger(amount) || amount < 0) {
    throw new Error('Invalid minor-unit product price in marketplace catalogue.');
  }
  return amount;
}

export function mapKpCategories(rows: CategoryRow[]): LiveCategory[] {
  return rows.map(row => ({ id: row.id, name: row.name, slug: row.slug }));
}

export function mapKpCreators(rows: CreatorProfileRow[]): LiveCreator[] {
  return rows.map(row => ({
    user_id: row.user_id,
    slug: row.slug,
    display_name: row.display_name,
    bio: row.bio ?? '',
    avatar_path: row.avatar_path ?? null,
    cover_path: row.cover_path ?? null,
  }));
}

export function mapKpProducts(rows: ProductRow[]): LiveProduct[] {
  return rows.map(row => ({
    id: row.id,
    creator_id: row.creator_id,
    category_id: row.category_id,
    name: row.name,
    slug: row.slug,
    description: row.description ?? '',
    product_type: row.product_type,
    currency: row.currency.trim(),
    base_price_minor: minorUnits(row.base_price_minor),
    image_url: null,
  }));
}
