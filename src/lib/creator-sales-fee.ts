/**
 * Pure creator-sales platform-fee calculation for the proposed KREATIVE POD policy.
 * The 5% fee applies after approved POD production cost is deducted from the
 * discounted paid merchandise amount. Provider charges are separate and excluded.
 * No balances, ledger entries, payments, or payouts are read or changed here.
 */
export const PLATFORM_SALES_FEE_BASIS_POINTS = 500;
export const BASIS_POINTS_DENOMINATOR = 10_000;

export interface CreatorSalesFeeBreakdown {
  paidMerchandiseMinor: number;
  approvedPodCostMinor: number;
  feeBaseMinor: number;
  feeBasisPoints: number;
  platformFeeMinor: number;
  creatorAmountBeforeProviderChargesMinor: number;
}

/** Round a non-negative integer-minor-unit fee half up, without floating point. */
export function calculateCreatorSalesPlatformFee(
  paidMerchandiseMinor: number,
  approvedPodCostMinor = 0,
  feeBasisPoints = PLATFORM_SALES_FEE_BASIS_POINTS,
): CreatorSalesFeeBreakdown {
  for (const [label, amount] of [
    ["Paid merchandise", paidMerchandiseMinor],
    ["Approved POD cost", approvedPodCostMinor],
  ] as const) {
    if (!Number.isSafeInteger(amount) || amount < 0) {
      throw new RangeError(`${label} must be a non-negative safe integer in minor units.`);
    }
  }
  if (approvedPodCostMinor > paidMerchandiseMinor) {
    throw new RangeError("Approved POD cost cannot exceed paid merchandise for a normal earning calculation.");
  }
  if (!Number.isSafeInteger(feeBasisPoints) || feeBasisPoints < 0 || feeBasisPoints > BASIS_POINTS_DENOMINATOR) {
    throw new RangeError("Fee basis points must be an integer between 0 and 10000.");
  }

  const feeBaseMinor = paidMerchandiseMinor - approvedPodCostMinor;
  const numerator = feeBaseMinor * feeBasisPoints;
  if (!Number.isSafeInteger(numerator)) {
    throw new RangeError("Creator sales fee calculation exceeds safe integer precision.");
  }
  const platformFeeMinor = Math.floor((numerator + BASIS_POINTS_DENOMINATOR / 2) / BASIS_POINTS_DENOMINATOR);

  return {
    paidMerchandiseMinor,
    approvedPodCostMinor,
    feeBaseMinor,
    feeBasisPoints,
    platformFeeMinor,
    creatorAmountBeforeProviderChargesMinor: feeBaseMinor - platformFeeMinor,
  };
}
