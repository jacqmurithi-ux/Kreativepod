import { describe, expect, it } from "vitest";
import {
  calculateCreatorSalesPlatformFee,
  PLATFORM_SALES_FEE_BASIS_POINTS,
} from "./creator-sales-fee";

describe("calculateCreatorSalesPlatformFee", () => {
  it("charges 5% after the approved POD cost is deducted", () => {
    expect(calculateCreatorSalesPlatformFee(200_000, 80_000)).toEqual({
      paidMerchandiseMinor: 200_000,
      approvedPodCostMinor: 80_000,
      feeBaseMinor: 120_000,
      feeBasisPoints: 500,
      platformFeeMinor: 6_000,
      creatorAmountBeforeProviderChargesMinor: 114_000,
    });
  });

  it("charges 5% of the discounted paid sale when there is no POD cost", () => {
    expect(calculateCreatorSalesPlatformFee(200_000)).toMatchObject({
      feeBaseMinor: 200_000,
      platformFeeMinor: 10_000,
      creatorAmountBeforeProviderChargesMinor: 190_000,
    });
  });

  it("uses the same sales-fee rule for digital products (zero POD cost)", () => {
    expect(calculateCreatorSalesPlatformFee(10_000, 0).platformFeeMinor).toBe(500);
  });

  it("does not include payment-provider charges in the platform fee calculation", () => {
    const result = calculateCreatorSalesPlatformFee(200_000, 80_000);
    expect(result.platformFeeMinor).toBe(6_000);
    expect(result.creatorAmountBeforeProviderChargesMinor).toBe(114_000);
  });

  it("rounds half up in integer minor units", () => {
    expect(calculateCreatorSalesPlatformFee(1).platformFeeMinor).toBe(0);
    expect(calculateCreatorSalesPlatformFee(10).platformFeeMinor).toBe(1);
    expect(calculateCreatorSalesPlatformFee(30).platformFeeMinor).toBe(2);
  });

  it("supports a versioned rate supplied by policy", () => {
    expect(calculateCreatorSalesPlatformFee(10_000, 2_000, 300)).toMatchObject({
      feeBasisPoints: 300,
      feeBaseMinor: 8_000,
      platformFeeMinor: 240,
      creatorAmountBeforeProviderChargesMinor: 7_760,
    });
  });

  it("uses the current 500-basis-point policy", () => {
    expect(PLATFORM_SALES_FEE_BASIS_POINTS).toBe(500);
  });

  it.each([-1, 1.5, Number.NaN, Number.MAX_SAFE_INTEGER + 1])(
    "rejects invalid sale amounts: %s",
    (amount) => expect(() => calculateCreatorSalesPlatformFee(amount)).toThrow(RangeError),
  );

  it.each([-1, 1.5, Number.NaN])(
    "rejects invalid POD costs: %s",
    (cost) => expect(() => calculateCreatorSalesPlatformFee(1_000, cost)).toThrow(RangeError),
  );

  it("rejects a POD cost greater than the paid sale", () => {
    expect(() => calculateCreatorSalesPlatformFee(1_000, 1_001)).toThrow(RangeError);
  });

  it.each([-1, 1.5, 10_001, Number.NaN])(
    "rejects invalid fee rates: %s",
    (rate) => expect(() => calculateCreatorSalesPlatformFee(1_000, 0, rate)).toThrow(RangeError),
  );

  it("calculates the largest safe minor-unit sale without floating-point intermediates", () => {
    expect(calculateCreatorSalesPlatformFee(Number.MAX_SAFE_INTEGER, 0, 500)).toMatchObject({
      platformFeeMinor: 450_359_962_737_050,
      creatorAmountBeforeProviderChargesMinor: 8_556_839_292_003_941,
    });
  });
});
