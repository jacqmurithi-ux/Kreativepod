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
  currency: 'KES';
  base_price_minor: number;
  image_url: string | null;
};

type KpCategoryRow = { id: string; name: string; slug: string };
type KpCreatorRow = { id: string; slug: string; display_name: string; bio: string | null; avatar_path?: string | null; cover_path?: string | null };
type KpProductRow = {
  id: string;
  creator_id: string;
  category_id: string | null;
  title: string;
  slug: string;
  description: string | null;
  price_kes: number | string;
};

function kesToMinorUnits(value: number | string): number {
  const amount = Number(value);
  if (!Number.isFinite(amount) || amount < 0) {
    throw new Error('Invalid KES product price in marketplace catalogue.');
  }
  return Math.round(amount * 100);
}

export function mapKpCategories(rows: KpCategoryRow[]): LiveCategory[] {
  return rows.map(row => ({ id: row.id, name: row.name, slug: row.slug }));
}

export function mapKpCreators(rows: KpCreatorRow[]): LiveCreator[] {
  return rows.map(row => ({
    user_id: row.id,
    slug: row.slug,
    display_name: row.display_name,
    bio: row.bio ?? '',
    avatar_path: row.avatar_path ?? null,
    cover_path: row.cover_path ?? null,
  }));
}

export function mapKpProducts(rows: KpProductRow[]): LiveProduct[] {
  return rows.map(row => ({
    id: row.id,
    creator_id: row.creator_id,
    category_id: row.category_id,
    name: row.title,
    slug: row.slug,
    description: row.description ?? '',
    // The current hosted catalogue has no product_type column. Until the
    // digital-entitlement model is reconciled, existing catalogue products
    // are presented as physical goods rather than guessed to be downloads.
    product_type: 'physical',
    currency: 'KES',
    base_price_minor: kesToMinorUnits(row.price_kes),
    image_url: null,
  }));
}
