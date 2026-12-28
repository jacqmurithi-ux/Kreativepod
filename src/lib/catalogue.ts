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
  id: string;
  slug: string;
  display_name: string;
  bio: string | null;
};
type ProductRow = {
  id: string;
  creator_id: string;
  category_id: string | null;
  title: string;
  slug: string;
  description: string;
  price_kes: number | string;
};

function kesToMinorUnits(value: number | string): number {
  const amount = Number(value);
  if (!Number.isSafeInteger(amount) || amount < 0 || !Number.isSafeInteger(amount * 100)) {
    throw new Error('Invalid whole-KES product price in hosted marketplace catalogue.');
  }
  return amount * 100;
}

export function mapKpCategories(rows: CategoryRow[]): LiveCategory[] {
  return rows.map(row => ({ id: row.id, name: row.name, slug: row.slug }));
}

/**
 * Production kp_creators are creator identities; product.creator_id references
 * kp_creators.id. The UI's historical user_id property is retained as an
 * internal view-model key only, not as a claim that this is auth.users.id.
 */
export function mapKpCreators(rows: CreatorRow[]): LiveCreator[] {
  return rows.map(row => ({
    user_id: row.id,
    slug: row.slug,
    display_name: row.display_name,
    bio: row.bio ?? '',
    avatar_path: null,
    cover_path: null,
  }));
}

export function mapKpProducts(rows: ProductRow[]): LiveProduct[] {
  return rows.map(row => ({
    id: row.id,
    creator_id: row.creator_id,
    category_id: row.category_id,
    name: row.title,
    slug: row.slug,
    description: row.description ?? '',
    // The hosted kp_products table has no product_type column. Until a
    // production-backed digital catalogue exists, do not infer digital goods.
    product_type: 'physical',
    currency: 'KES',
    // Hosted price_kes is whole Kenyan shillings; UI prices are minor units.
    base_price_minor: kesToMinorUnits(row.price_kes),
    // The production inventory supplied so far has no verified media relation.
    image_url: null,
  }));
}
