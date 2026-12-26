import { describe, expect, it } from "vitest";
import {
  calculatePlatformPayoutFee,
  PLATFORM_PAYOUT_FEE_BASIS_POINTS,
} from "./payout-fee";

describe("calculatePlatformPayoutFee", () => {
  it("uses the 5% policy and leaves 95% to the creator", () => {
    expect(calculatePlatformPayoutFee(200_000)).toEqual({
      eligiblePayoutMinor: 200_000,
      feeBasisPoints: 500,
      platformFeeMinor: 10_000,
      creatorNetMinor: 190_000,
    });
  });

  it("does not charge held or ineligible earnings when caller excludes them", () => {
    expect(calculatePlatformPayoutFee(150_000).platformFeeMinor).toBe(7_500);
  });

  it("rounds half up in integer minor units", () => {
    expect(calculatePlatformPayoutFee(1).platformFeeMinor).toBe(0);
    expect(calculatePlatformPayoutFee(10).platformFeeMinor).toBe(1);
    expect(calculatePlatformPayoutFee(30).platformFeeMinor).toBe(2);
  });

  it("supports a versioned rate supplied by policy", () => {
    expect(calculatePlatformPayoutFee(10_000, 300)).toMatchObject({
      feeBasisPoints: 300,
      platformFeeMinor: 300,
      creatorNetMinor: 9_700,
    });
  });

  it("does not apply provider charges or a second checkout fee", () => {
    const result = calculatePlatformPayoutFee(200_000);
    expect(result.platformFeeMinor).toBe(10_000);
    expect(result.creatorNetMinor).toBe(190_000);
    expect(result.feeBasisPoints).toBe(PLATFORM_PAYOUT_FEE_BASIS_POINTS);
  });

  it.each([-1, 1.5, Number.NaN, Number.MAX_SAFE_INTEGER + 1])(
    "rejects invalid payout amounts: %s",
    (amount) => {
      expect(() => calculatePlatformPayoutFee(amount)).toThrow(RangeError);
    },
  );

  it.each([-1, 1.5, 10_001, Number.NaN])(
    "rejects invalid fee rates: %s",
    (rate) => {
      expect(() => calculatePlatformPayoutFee(1_000, rate)).toThrow(RangeError);
    },
  );

  it("rejects arithmetic that would exceed safe integer precision", () => {
    expect(() =>
      calculatePlatformPayoutFee(Number.MAX_SAFE_INTEGER, 500),
    ).toThrow(RangeError);
  });
});
