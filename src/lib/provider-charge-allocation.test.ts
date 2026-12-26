import { describe, expect, it } from "vitest";
import { allocateProviderCharge } from "./provider-charge-allocation";

describe("allocateProviderCharge", () => {
  it("allocates pro rata by discounted paid item value and reconciles exactly", () => {
    expect(allocateProviderCharge(10, [
      { orderItemId: "item-a", allocationBaseMinor: 100 },
      { orderItemId: "item-b", allocationBaseMinor: 200 },
      { orderItemId: "item-c", allocationBaseMinor: 300 },
    ])).toEqual([
      { orderItemId: "item-a", allocationBaseMinor: 100, allocatedChargeMinor: 2 },
      { orderItemId: "item-b", allocationBaseMinor: 200, allocatedChargeMinor: 3 },
      { orderItemId: "item-c", allocationBaseMinor: 300, allocatedChargeMinor: 5 },
    ]);
  });

  it("uses stable order-item ID ordering to break equal remainders", () => {
    expect(allocateProviderCharge(1, [
      { orderItemId: "item-b", allocationBaseMinor: 100 },
      { orderItemId: "item-a", allocationBaseMinor: 100 },
    ])).toEqual([
      { orderItemId: "item-a", allocationBaseMinor: 100, allocatedChargeMinor: 1 },
      { orderItemId: "item-b", allocationBaseMinor: 100, allocatedChargeMinor: 0 },
    ]);
  });

  it("returns zero allocations when the provider charge is zero", () => {
    expect(allocateProviderCharge(0, [
      { orderItemId: "item-b", allocationBaseMinor: 0 },
      { orderItemId: "item-a", allocationBaseMinor: 0 },
    ])).toEqual([
      { orderItemId: "item-a", allocationBaseMinor: 0, allocatedChargeMinor: 0 },
      { orderItemId: "item-b", allocationBaseMinor: 0, allocatedChargeMinor: 0 },
    ]);
  });

  it("requires positive sales bases for a positive provider charge", () => {
    expect(() => allocateProviderCharge(1, [
      { orderItemId: "item-a", allocationBaseMinor: 0 },
    ])).toThrow(RangeError);
  });

  it("rejects an empty item list for a positive provider charge", () => {
    expect(() => allocateProviderCharge(1, [])).toThrow(RangeError);
  });

  it("rejects duplicate order-item IDs", () => {
    expect(() => allocateProviderCharge(1, [
      { orderItemId: "item-a", allocationBaseMinor: 1 },
      { orderItemId: "item-a", allocationBaseMinor: 1 },
    ])).toThrow(RangeError);
  });

  it.each([-1, 1.5, Number.NaN, Number.MAX_SAFE_INTEGER + 1])(
    "rejects invalid provider charges: %s",
    (amount) => expect(() => allocateProviderCharge(amount, [
      { orderItemId: "item-a", allocationBaseMinor: 1 },
    ])).toThrow(RangeError),
  );

  it.each([-1, 1.5, Number.NaN, Number.MAX_SAFE_INTEGER + 1])(
    "rejects invalid allocation bases: %s",
    (amount) => expect(() => allocateProviderCharge(1, [
      { orderItemId: "item-a", allocationBaseMinor: amount },
    ])).toThrow(RangeError),
  );
});
