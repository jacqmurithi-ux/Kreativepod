export type HostedCreator = {
  id: string;
  slug: string;
  display_name: string;
  bio: string | null;
  status: string;
  created_at: string;
  updated_at: string;
};

export type CreatorPortalProfile = {
  creatorId: string;
  slug: string;
  displayName: string;
  bio: string;
  status: string;
};

export type CreatorPortalApplication = {
  id: string;
  applicantUserId: string;
  displayName: string;
  businessName: string | null;
  category: string;
  bio: string;
  publicLink: string | null;
  locationLabel: string | null;
  status: string;
  reviewerUserId: string | null;
  reviewedAt: string | null;
  submittedAt: string;
};

export function mapHostedCreator(row: HostedCreator): CreatorPortalProfile {
  return {
    creatorId: row.id,
    slug: row.slug,
    displayName: row.display_name,
    bio: row.bio ?? '',
    status: row.status,
  };
}

export function mapHostedCreatorApplication(row: HostedCreatorApplication): CreatorPortalApplication {
  return {
    id: row.id,
    applicantUserId: row.applicant_user_id,
    displayName: row.display_name,
    businessName: row.business_name,
    category: row.category,
    bio: row.bio,
    publicLink: row.public_link,
    locationLabel: row.location_label,
    status: row.status,
    reviewerUserId: row.reviewer_user_id,
    reviewedAt: row.reviewed_at,
    submittedAt: row.created_at,
  };
}

export type HostedCreatorMembership = {
  creator_id: string;
  user_id: string;
  membership_role: string;
  status: string;
};

export type HostedCreatorApplication = {
  id: string;
  applicant_user_id: string;
  display_name: string;
  business_name: string | null;
  category: string;
  bio: string;
  public_link: string | null;
  location_label: string | null;
  status: string;
  reviewer_user_id: string | null;
  reviewed_at: string | null;
  created_at: string;
};

export type HostedCreatorProduct = {
  id: string;
  creator_id: string;
  category_id: string | null;
  title: string;
  slug: string;
  description: string;
  price_kes: number | string;
  status: string;
  condition: string | null;
  created_at: string;
};

export type HostedProductVariant = {
  id: string;
  product_id: string;
  creator_id: string;
  sku: string | null;
  size_label: string | null;
  color_label: string | null;
  attributes: Record<string, unknown>;
  price_override_kes: number | string | null;
};

export type HostedVariantInventory = {
  variant_id: string;
  quantity_on_hand: number;
  quantity_reserved: number;
};

export type CreatorPortalProduct = {
  id: string;
  creatorId: string;
  categoryId: string | null;
  name: string;
  slug: string;
  description: string;
  status: string;
  currency: 'KES';
  basePriceMinor: number;
  createdAt: string;
};

export type CreatorPortalVariant = {
  id: string;
  productId: string;
  sku: string | null;
  name: string;
  priceMinor: number;
  quantityOnHand: number;
  quantityReserved: number;
};

export function kesToMinorUnits(value: number | string): number {
  const amount = Number(value);
  if (!Number.isSafeInteger(amount) || amount < 0) {
    throw new Error('KES price must be a non-negative whole-shilling amount.');
  }
  return amount * 100;
}

export function mapHostedCreatorProduct(row: HostedCreatorProduct): CreatorPortalProduct {
  return {
    id: row.id,
    creatorId: row.creator_id,
    categoryId: row.category_id,
    name: row.title,
    slug: row.slug,
    description: row.description ?? '',
    status: row.status,
    currency: 'KES',
    basePriceMinor: kesToMinorUnits(row.price_kes),
    createdAt: row.created_at,
  };
}

export function mapHostedProductVariants(
  variants: HostedProductVariant[],
  inventory: HostedVariantInventory[],
  productBasePriceKes: number | string,
): CreatorPortalVariant[] {
  const stockByVariant = new Map(inventory.map(row => [row.variant_id, row]));
  return variants.map(row => {
    const stock = stockByVariant.get(row.id);
    const price = row.price_override_kes;
    const labels = [row.size_label, row.color_label].filter(Boolean);
    return {
      id: row.id,
      productId: row.product_id,
      sku: row.sku,
      name: labels.length ? labels.join(' / ') : 'Default variant',
      priceMinor: kesToMinorUnits(price ?? productBasePriceKes),
      quantityOnHand: stock?.quantity_on_hand ?? 0,
      quantityReserved: stock?.quantity_reserved ?? 0,
    };
  });
}

export function isCreatorOwner(
  memberships: HostedCreatorMembership[],
  creatorId: string,
  userId: string,
): boolean {
  return memberships.some(row =>
    row.creator_id === creatorId &&
    row.user_id === userId &&
    row.membership_role === 'owner' &&
    row.status === 'active',
  );
}
