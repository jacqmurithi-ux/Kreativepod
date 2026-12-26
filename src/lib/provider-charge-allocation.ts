/**
 * Deterministically allocate an actual payment-provider charge to creator
 * order items in proportion to each item's discounted paid merchandise value.
 *
 * Uses BigInt for exact integer arithmetic and largest-remainder rounding.
 * Ties are resolved by ascending orderItemId, so retries produce identical rows.
 * This is arithmetic only; it does not call a provider or write the ledger.
 */
export interface ProviderChargeAllocationInput {
  orderItemId: string;
  allocationBaseMinor: number;
}

export interface ProviderChargeAllocation {
  orderItemId: string;
  allocationBaseMinor: number;
  allocatedChargeMinor: number;
}

export function allocateProviderCharge(
  providerChargeTotalMinor: number,
  items: ProviderChargeAllocationInput[],
): ProviderChargeAllocation[] {
  if (!Number.isSafeInteger(providerChargeTotalMinor) || providerChargeTotalMinor < 0) {
    throw new RangeError("Provider charge must be a non-negative safe integer in minor units.");
  }
  if (items.length === 0) {
    if (providerChargeTotalMinor === 0) return [];
    throw new RangeError("A positive provider charge requires at least one order item.");
  }

  const ids = new Set<string>();
  let totalBase = 0n;
  for (const item of items) {
    if (!item.orderItemId.trim()) throw new RangeError("Every order item requires a stable non-empty ID.");
    if (ids.has(item.orderItemId)) throw new RangeError("Order item IDs must be unique.");
    ids.add(item.orderItemId);
    if (!Number.isSafeInteger(item.allocationBaseMinor) || item.allocationBaseMinor < 0) {
      throw new RangeError("Allocation bases must be non-negative safe integers in minor units.");
    }
    totalBase += BigInt(item.allocationBaseMinor);
  }

  if (providerChargeTotalMinor === 0) {
    return items
      .map((item) => ({ ...item, allocatedChargeMinor: 0 }))
      .sort((a, b) => a.orderItemId.localeCompare(b.orderItemId));
  }
  if (totalBase === 0n) {
    throw new RangeError("A positive provider charge cannot be allocated across zero-value sales.");
  }

  const charge = BigInt(providerChargeTotalMinor);
  const shares = items.map((item) => {
    const numerator = charge * BigInt(item.allocationBaseMinor);
    const floor = numerator / totalBase;
    const remainder = numerator % totalBase;
    return {
      orderItemId: item.orderItemId,
      allocationBaseMinor: item.allocationBaseMinor,
      allocatedChargeMinor: Number(floor),
      remainder,
    };
  });

  const allocatedFloorTotal = shares.reduce((sum, share) => sum + BigInt(share.allocatedChargeMinor), 0n);
  const remaining = Number(charge - allocatedFloorTotal);
  shares.sort((a, b) => {
    if (a.remainder === b.remainder) return a.orderItemId.localeCompare(b.orderItemId);
    return a.remainder > b.remainder ? -1 : 1;
  });
  for (let i = 0; i < remaining; i += 1) {
    shares[i].allocatedChargeMinor += 1;
  }

  return shares
    .map(({ remainder: _remainder, ...share }) => share)
    .sort((a, b) => a.orderItemId.localeCompare(b.orderItemId));
}
