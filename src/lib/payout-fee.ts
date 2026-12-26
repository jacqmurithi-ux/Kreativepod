/**
 * Pure payout-fee calculation for the proposed KREATIVE POD revenue policy.
 *
 * This module performs arithmetic only. It does not read balances, create
 * ledger entries, initiate transfers, or activate payouts.
 */
export const PLATFORM_PAYOUT_FEE_BASIS_POINTS = 500;
export const BASIS_POINTS_DENOMINATOR = 10_000;

export interface PayoutFeeBreakdown {
  eligiblePayoutMinor: number;
  feeBasisPoints: number;
  platformFeeMinor: number;
  creatorNetMinor: number;
}

/**
 * Round a non-negative integer-minor-unit fee half up, without floating point.
 */
export function calculatePlatformPayoutFee(
  eligiblePayoutMinor: number,
  feeBasisPoints = PLATFORM_PAYOUT_FEE_BASIS_POINTS,
): PayoutFeeBreakdown {
  if (!Number.isSafeInteger(eligiblePayoutMinor) || eligiblePayoutMinor < 0) {
    throw new RangeError("Eligible payout must be a non-negative safe integer in minor units.");
  }

  if (
    !Number.isSafeInteger(feeBasisPoints) ||
    feeBasisPoints < 0 ||
    feeBasisPoints > BASIS_POINTS_DENOMINATOR
  ) {
    throw new RangeError("Fee basis points must be an integer between 0 and 10000.");
  }

  const numerator = eligiblePayoutMinor * feeBasisPoints;
  if (!Number.isSafeInteger(numerator)) {
    throw new RangeError("Payout fee calculation exceeds safe integer precision.");
  }

  const platformFeeMinor = Math.floor(
    (numerator + BASIS_POINTS_DENOMINATOR / 2) / BASIS_POINTS_DENOMINATOR,
  );

  return {
    eligiblePayoutMinor,
    feeBasisPoints,
    platformFeeMinor,
    creatorNetMinor: eligiblePayoutMinor - platformFeeMinor,
  };
}

/**
 * Only eligible earnings are passed to this function. Held, disputed,
 * unverified, reversed, or carried-forward amounts must be excluded upstream.
 * Separately disclosed payment-provider charges are intentionally not included.
 */
