import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import MemberExperience from './MemberExperience';

const mocks = vi.hoisted(() => ({
  getUser: vi.fn(), from: vi.fn(), rpc: vi.fn(), invoke: vi.fn(),
  profile: { id: 'member-a' as string, display_name: 'Member A' as string, avatar_path: null as string | null },
  saved: [{ product_id: 'product-a', created_at: '2026-12-23T10:00:00.000Z' }],
  notices: [{ id: 41, title: 'Creator update', body: 'Your application has an update.', created_at: '2026-12-23T10:00:00.000Z', read_at: null }],
  orders: [{ id: 'order-a', order_number: 'KP-2026-0001', currency: 'KES', merchandise_subtotal_minor: 125000, discount_total_minor: 0, total_minor: 125000, delivery_method: 'pickup', status: 'pending_payment', payment_status: 'unpaid', created_at: '2026-12-24T10:00:00.000Z' }],
  orderItems: [{ id: 'item-a', order_id: 'order-a', product_name_snapshot: 'Sample print', variant_name_snapshot: 'A3 matte', quantity: 2, unit_price_minor: 62500, merchandise_total_minor: 125000, currency: 'KES' }],
  product: { id: 'product-a', name: 'Sample print', slug: 'sample-print', description: 'A saved marketplace product.', currency: 'KES', base_price_minor: 125000, product_type: 'physical', creator_id: 'creator-a' },
  profileUpdates: [] as Array<Record<string, unknown>>,
  deletes: [] as Array<Record<string, unknown>>,
  rpcCalls: [] as Array<{ name: string; args: Record<string, unknown> }>,
}));

vi.mock('./lib/supabase', () => ({
  supabase: { auth: { getUser: mocks.getUser }, from: mocks.from, rpc: mocks.rpc, functions: { invoke: mocks.invoke } },
}));

function queryFor(table: string) {
  let operation = 'select';
  let payload: Record<string, unknown> = {};
  const query: any = {
    select: vi.fn(() => query), eq: vi.fn(() => query), order: vi.fn(() => query),
    limit: vi.fn(() => query), in: vi.fn(() => query),
    single: vi.fn(async () => table === 'profiles'
      ? { data: { ...mocks.profile }, error: null }
      : { data: null, error: { message: 'Unexpected single query' } }),
    update: vi.fn((value: Record<string, unknown>) => { operation = 'update'; payload = value; return query; }),
    delete: vi.fn(() => { operation = 'delete'; return query; }),
    then: (resolve: (value: unknown) => unknown, reject: (reason: unknown) => unknown) => {
      let result: unknown = { data: [], error: null };
      if (table === 'member_saved_products' && operation === 'select') result = { data: [...mocks.saved], error: null };
      if (table === 'user_notifications' && operation === 'select') result = { data: [...mocks.notices], error: null };
      if (table === 'kp_orders' && operation === 'select') result = { data: [...mocks.orders], error: null };
      if (table === 'kp_order_items' && operation === 'select') result = { data: [...mocks.orderItems], error: null };
      if (table === 'products' && operation === 'select') result = { data: [mocks.product], error: null };
      if (table === 'profiles' && operation === 'update') {
        mocks.profileUpdates.push(payload); mocks.profile = { ...mocks.profile, ...payload };
        result = { data: null, error: null };
      }
      if (table === 'member_saved_products' && operation === 'delete') {
        mocks.deletes.push({ table, operation }); mocks.saved = [];
        result = { data: null, error: null };
      }
      return Promise.resolve(result).then(resolve, reject);
    },
  };
  return query;
}

describe('signed-in member journey', () => {
  let host: HTMLDivElement;
  let root: Root;
  beforeEach(() => {
    mocks.getUser.mockResolvedValue({ data: { user: { id: 'member-a', email: 'member-a@example.test' } }, error: null });
    mocks.profile = { id: 'member-a', display_name: 'Member A', avatar_path: null };
    mocks.saved = [{ product_id: 'product-a', created_at: '2026-12-23T10:00:00.000Z' }];
    mocks.notices = [{ id: 41, title: 'Creator update', body: 'Your application has an update.', created_at: '2026-12-23T10:00:00.000Z', read_at: null }];
    mocks.orders = [{ id: 'order-a', order_number: 'KP-2026-0001', currency: 'KES', merchandise_subtotal_minor: 125000, discount_total_minor: 0, total_minor: 125000, delivery_method: 'pickup', status: 'pending_payment', payment_status: 'unpaid', created_at: '2026-12-24T10:00:00.000Z' }];
    mocks.orderItems = [{ id: 'item-a', order_id: 'order-a', product_name_snapshot: 'Sample print', variant_name_snapshot: 'A3 matte', quantity: 2, unit_price_minor: 62500, merchandise_total_minor: 125000, currency: 'KES' }];
    mocks.invoke.mockReset();
    mocks.profileUpdates = []; mocks.deletes = []; mocks.rpcCalls = [];
    mocks.from.mockImplementation((table: string) => queryFor(table));
    mocks.rpc.mockImplementation(async (name: string, args: Record<string, unknown>) => {
      mocks.rpcCalls.push({ name, args }); return { data: null, error: null };
    });
    host = document.createElement('div'); document.body.appendChild(host); root = createRoot(host);
  });
  afterEach(async () => {
    await act(async () => root.unmount()); host.remove(); vi.clearAllMocks();
  });

  it('loads a member, updates profile, removes a saved product and reads a notification', async () => {
    await act(async () => { root.render(<MemberExperience />); await new Promise(resolve => setTimeout(resolve, 0)); });
    expect((host.querySelector('input:not([readonly])') as HTMLInputElement).value).toBe('Member A');
    expect((host.querySelector('input[readonly]') as HTMLInputElement).value).toBe('member-a@example.test');
    expect(host.textContent).toContain('Sample print');
    expect(host.textContent).toContain('Creator update');

    const displayName = host.querySelector('input:not([readonly])') as HTMLInputElement;
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')?.set?.call(displayName, 'Member A Updated');
    await act(async () => displayName.dispatchEvent(new Event('input', { bubbles: true })));
    await act(async () => {
      host.querySelector('form')?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });
    expect(mocks.profileUpdates).toContainEqual({ display_name: 'Member A Updated' });
    expect(host.textContent).toContain('Your account profile has been updated.');

    const removeButton = [...host.querySelectorAll('button')].find(button => button.textContent?.trim() === 'Remove');
    expect(removeButton).toBeTruthy();
    await act(async () => { removeButton?.dispatchEvent(new MouseEvent('click', { bubbles: true })); await new Promise(resolve => setTimeout(resolve, 0)); });
    expect(mocks.deletes).toHaveLength(1);
    expect(host.textContent).toContain('Product removed from your saved list.');

    const readButton = [...host.querySelectorAll('button')].find(button => button.textContent?.trim() === 'Mark read');
    expect(readButton).toBeTruthy();
    await act(async () => { readButton?.dispatchEvent(new MouseEvent('click', { bubbles: true })); await new Promise(resolve => setTimeout(resolve, 0)); });
    expect(mocks.rpcCalls).toContainEqual({ name: 'mark_notification_read', args: { notification_id: 41 } });
    expect(host.textContent).not.toContain('Mark read');
  });


  it('shows immutable product and variant snapshots with the member order', async () => {
    await act(async () => { root.render(<MemberExperience />); await new Promise(resolve => setTimeout(resolve, 0)); });
    expect(host.textContent).toContain('Sample print — A3 matte × 2');
    expect(host.textContent).toContain('KES 625.00 each');
    expect(host.textContent).toContain('line total KES 1,250.00');
  });

  it('loads private order history and refreshes payment, attempt and reservation evidence', async () => {
    mocks.invoke.mockResolvedValue({
      data: {
        order_status: 'processing',
        payment_status: 'paid',
        attempts: [{ status: 'succeeded', provider_reference: 'kp_redacted_ref_01', verified_at: '2026-12-24T10:05:00.000Z' }],
        reservation_active: true,
        reservation_expires_at: '2026-12-24T10:30:00.000Z',
      },
      error: null,
    });
    await act(async () => { root.render(<MemberExperience />); await new Promise(resolve => setTimeout(resolve, 0)); });
    expect(host.textContent).toContain('KP-2026-0001');
    expect(host.textContent).toContain('unpaid');
    const refresh = [...host.querySelectorAll('button')].find(button => button.textContent?.trim() === 'Refresh payment status');
    expect(refresh).toBeTruthy();
    await act(async () => {
      refresh?.dispatchEvent(new MouseEvent('click', { bubbles: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });
    expect(mocks.invoke).toHaveBeenCalledWith('paystack-payments', { body: { action: 'status', order_id: 'order-a' } });
    expect(host.textContent).toContain('paid');
    expect(host.textContent).toContain('processing');
    expect(host.textContent).toContain('succeeded');
    expect(host.textContent).toContain('kp_redacted_ref_01');
    expect(host.textContent).toContain('Inventory reservation: active');
    expect(host.textContent).toContain('Payment status refreshed from the secure order record.');
  });

  it('explains an expired unpaid member order after secure status refresh', async () => {
    mocks.invoke.mockResolvedValue({
      data: {
        order_status: 'expired',
        payment_status: 'unpaid',
        attempts: [],
        reservation_active: false,
        reservation_expires_at: '2026-12-24T10:30:00.000Z',
      },
      error: null,
    });
    await act(async () => { root.render(<MemberExperience />); await new Promise(resolve => setTimeout(resolve, 0)); });
    const refresh = [...host.querySelectorAll('button')].find(button => button.textContent?.trim() === 'Refresh payment status');
    expect(refresh).toBeTruthy();
    await act(async () => {
      refresh?.dispatchEvent(new MouseEvent('click', { bubbles: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });
    expect(host.textContent).toContain('expired');
    expect(host.textContent).toContain('stock reservation was released');
    expect(host.textContent).toContain('Do not start a new payment');
    expect(host.textContent).toContain('manual reconciliation');
  });

  it('does not expose account data without an authenticated session', async () => {
    mocks.getUser.mockResolvedValue({ data: { user: null }, error: null });
    await act(async () => { root.render(<MemberExperience />); await new Promise(resolve => setTimeout(resolve, 0)); });
    expect(host.textContent).toContain('Member space unavailable');
    expect(host.textContent).not.toContain('Sample print');
  });
});
