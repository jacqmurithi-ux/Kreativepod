import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import CartPanel, { AddToCartButton } from './CommerceCart';

const mocks = vi.hoisted(() => ({
  getUser: vi.fn(),
  rpc: vi.fn(),
  invoke: vi.fn(),
  from: vi.fn(),
}));

vi.mock('./lib/supabase', () => ({
  supabase: {
    auth: { getUser: mocks.getUser },
    rpc: mocks.rpc,
    from: mocks.from,
    functions: { invoke: mocks.invoke },
  },
}));

vi.mock('./lib/guestCart', () => ({
  getGuestCartCredential: () => 'a'.repeat(64),
}));

vi.mock('./lib/guestOrder', () => ({
  createGuestIdempotencyKey: () => 'b'.repeat(64),
  createGuestSecret: () => 'c'.repeat(64),
}));

const order = {
  order_number: 'KP-2026-0042',
  status: 'pending_payment',
  payment_status: 'unpaid',
  currency: 'KES',
  merchandise_subtotal_minor: 245000,
  delivery_fee_minor: 0,
  delivery_method: 'pickup',
  total_minor: 245000,
  items: [{ product_name: 'Sample tee', variant_name: 'Large', quantity: 1, unit_price_minor: 245000, line_total_minor: 245000, currency: 'KES' }],
};

describe('guest order payment status journey', () => {
  let host: HTMLDivElement;
  let root: Root;

  beforeEach(() => {
    mocks.getUser.mockResolvedValue({ data: { user: null }, error: null });
    mocks.rpc.mockImplementation(async (name: string) => {
      if (name === 'kp_guest_cart_get') return { data: [], error: null };
      if (name === 'kp_guest_order_lookup') return { data: [order], error: null };
      return { data: null, error: null };
    });
    mocks.invoke.mockReset();
    mocks.from.mockReset();
    host = document.createElement('div');
    document.body.appendChild(host);
    root = createRoot(host);
  });

  afterEach(async () => {
    await act(async () => root.unmount());
    host.remove();
    vi.clearAllMocks();
  });

  async function renderCart() {
    await act(async () => {
      root.render(<CartPanel />);
      await new Promise(resolve => setTimeout(resolve, 0));
    });
  }

  it('loads a published product option and adds it to the guest marketplace cart', async () => {
    const query: Record<string, any> = {};
    query.select = () => query;
    query.eq = () => query;
    query.order = async () => ({
      data: [{ id: 'variant-1', name: 'Large', price_minor: 245000 }],
      error: null,
    });
    mocks.from.mockReturnValue(query);
    mocks.rpc.mockImplementation(async (name: string) => {
      if (name === 'kp_guest_cart_add_item') return { data: null, error: null };
      return { data: [], error: null };
    });

    await act(async () => {
      root.render(<AddToCartButton productId="product-1" />);
      await new Promise(resolve => setTimeout(resolve, 0));
    });
    const addButton = [...host.querySelectorAll('button')].find(button => button.textContent?.includes('Add to bag'));
    expect(addButton).toBeTruthy();
    await act(async () => {
      addButton?.dispatchEvent(new MouseEvent('click', { bubbles: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });

    expect(mocks.from).toHaveBeenCalledWith('product_variants');
    expect(mocks.rpc).toHaveBeenCalledWith('kp_guest_cart_add_item', {
      p_guest_token: 'a'.repeat(64),
      p_product_id: 'product-1',
      p_variant_id: 'variant-1',
      p_quantity: 1,
    });
    expect(host.textContent).toContain('Added to your bag.');
  });


  it('requires a guest telephone number before placing a pickup order', async () => {
    mocks.rpc.mockImplementation(async (name: string) => {
      if (name === 'kp_guest_cart_get') return { data: [{
        cart_item_id: 'cart-item-1', product_id: 'product-1', product_name: 'Sample tee',
        product_type: 'physical', variant_id: 'variant-1', variant_name: 'Large',
        price_minor: 245000, currency: 'KES', quantity: 1,
      }], error: null };
      if (name === 'kp_guest_order_lookup') return { data: [order], error: null };
      return { data: null, error: null };
    });
    await renderCart();
    expect(host.textContent).toContain('Place a pickup order');
    const phone = [...host.querySelectorAll('input[type="tel"]')] as HTMLInputElement[];
    expect(phone.length).toBeGreaterThan(0);
    expect(phone.some(input => input.required && input.minLength === 7)).toBe(true);
    expect([...host.querySelectorAll('label')].some(label => label.textContent?.includes('Phone number'))).toBe(true);
  });

  async function enterGuestCredentials() {
    const inputs = host.querySelectorAll('input');
    const orderInput = inputs[0] as HTMLInputElement;
    const secretInput = inputs[1] as HTMLInputElement;
    await act(async () => {
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')?.set?.call(orderInput, ' KP-2026-0042 ');
      orderInput.dispatchEvent(new Event('input', { bubbles: true }));
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')?.set?.call(secretInput, '  ' + 'a'.repeat(64) + '  ');
      secretInput.dispatchEvent(new Event('input', { bubbles: true }));
    });
  }


  it('places a signed-in pickup order through the authenticated transactional command', async () => {
    mocks.getUser.mockResolvedValue({ data: { user: { id: 'customer-1', email: 'member@example.test' } }, error: null });
    mocks.from.mockImplementation((table: string) => {
      const query: Record<string, unknown> = {};
      query.select = () => query;
      query.eq = () => query;
      query.order = async () => ({
        data: [{ id: 'cart-item-1', product_id: 'product-1', variant_id: 'variant-1', quantity: 1 }],
        error: null,
      });
      query.maybeSingle = async () => ({ data: { id: 'cart-1' }, error: null });
      query.in = async () => ({
        data: table === 'products'
          ? [{ id: 'product-1', name: 'Member tee', currency: 'KES', product_type: 'physical' }]
          : [{ id: 'variant-1', name: 'Large', price_minor: 245000 }],
        error: null,
      });
      return query;
    });
    mocks.rpc.mockImplementation(async (name: string) => {
      if (name === 'kp_order_create_pickup') {
        return { data: [{ order_id: 'order-1', order_number: 'KP-2026-MEMBER-01', total_minor: 245000 }], error: null };
      }
      return { data: null, error: null };
    });

    await renderCart();
    expect(host.textContent).toContain('Place a pickup order');
    expect(host.textContent).toContain('signed-in account');
    const orderForm = host.querySelector('form');
    expect(orderForm).toBeTruthy();
    await act(async () => {
      orderForm?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });

    expect(mocks.rpc).toHaveBeenCalledWith('kp_order_create_pickup', {
      p_idempotency_key: 'b'.repeat(64),
    });
    expect(host.textContent).toContain('KP-2026-MEMBER-01');
    expect(host.textContent).toContain('KES 2450.00');
    expect(host.textContent).toContain('Payment status: Unpaid');
    expect(host.textContent).toContain('linked to your signed-in account');
    expect(mocks.invoke).not.toHaveBeenCalled();
  });

  it('quotes and places a signed-in delivery order without exposing address data', async () => {
    mocks.getUser.mockResolvedValue({ data: { user: { id: 'customer-1', email: 'member@example.test' } }, error: null });
    mocks.from.mockImplementation((table: string) => {
      const query: Record<string, unknown> = {};
      query.select = () => query;
      query.eq = () => query;
      query.order = async () => ({ data: [{ id: 'cart-item-1', product_id: 'product-1', variant_id: 'variant-1', quantity: 1 }], error: null });
      query.maybeSingle = async () => ({ data: { id: 'cart-1' }, error: null });
      query.in = async () => ({
        data: table === 'products'
          ? [{ id: 'product-1', name: 'Member tee', currency: 'KES', product_type: 'physical' }]
          : [{ id: 'variant-1', name: 'Large', price_minor: 245000 }],
        error: null,
      });
      return query;
    });
    mocks.rpc.mockImplementation(async (name: string) => {
      if (name === 'kp_member_delivery_quote') return {
        data: [{ quote_id: 'quote-1', delivery_fee_minor: 25000, currency: 'KES', expires_at: '2026-12-27T12:15:00.000Z' }],
        error: null,
      };
      if (name === 'kp_member_order_create_delivery') return {
        data: [{ order_id: 'order-2', order_number: 'KP-2026-MEMBER-DELIVERY', merchandise_subtotal_minor: 245000, delivery_fee_minor: 25000, total_minor: 270000 }],
        error: null,
      };
      return { data: null, error: null };
    });

    await renderCart();
    const fields: Record<string, string> = {
      'Recipient name': 'Member Recipient',
      'Delivery phone': '+254700000000',
      'Street, building, estate or landmark': '12 Example Lane',
      'Town': 'Nairobi',
      'County': 'Nairobi',
    };
    for (const [labelText, value] of Object.entries(fields)) {
      const label = [...host.querySelectorAll('label')].find(node => node.textContent?.startsWith(labelText));
      const input = label?.querySelector('input') as HTMLInputElement | null;
      expect(input).toBeTruthy();
      await act(async () => {
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')?.set?.call(input, value);
        input?.dispatchEvent(new Event('input', { bubbles: true }));
      });
    }

    const forms = host.querySelectorAll('form');
    await act(async () => {
      forms[1]?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });
    expect(mocks.rpc).toHaveBeenCalledWith('kp_member_delivery_quote', {
      p_recipient_name: 'Member Recipient',
      p_phone: '+254700000000',
      p_address_text: '12 Example Lane',
      p_town: 'Nairobi',
      p_county: 'Nairobi',
      p_delivery_instructions: null,
    });
    expect(host.textContent).toContain('Delivery fee: KES 250.00');
    expect(host.textContent).toContain('Order total: KES 2700.00');

    const updatedForms = host.querySelectorAll('form');
    await act(async () => {
      updatedForms[2]?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });
    expect(mocks.rpc).toHaveBeenCalledWith('kp_member_order_create_delivery', {
      p_delivery_quote_id: 'quote-1',
      p_idempotency_key: 'b'.repeat(64),
    });
    expect(host.textContent).toContain('KP-2026-MEMBER-DELIVERY');
    expect(host.textContent).toContain('KES 250.00');
    expect(host.textContent).toContain('KES 2700.00');
    expect(host.textContent).toContain('Payment status: Unpaid');
    expect(mocks.invoke).not.toHaveBeenCalled();
  });

  it('looks up a guest order and refreshes only its authorized redacted payment projection', async () => {
    mocks.invoke.mockResolvedValue({
      data: {
        order_status: 'processing',
        payment_status: 'paid',
        total_minor: 245000,
        attempts: [{
          status: 'succeeded',
          provider_reference: 'kp_redacted_guest_ref_42',
          verified_at: '2026-12-27T06:00:00.000Z',
        }],
        reservation_active: true,
        reservation_expires_at: '2026-12-27T06:20:00.000Z',
        customer_email: 'must-not-render@example.test',
        order_access_secret: 'must-not-render-secret',
        raw_provider_payload: { card_number: 'must-not-render' },
      },
      error: null,
    });

    await renderCart();
    await enterGuestCredentials();
    const lookup = [...host.querySelectorAll('button')].find(button => button.textContent?.trim() === 'Find order');
    expect(lookup).toBeTruthy();
    await act(async () => {
      host.querySelector('form')?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });

    expect(mocks.rpc).toHaveBeenCalledWith('kp_guest_order_lookup', {
      p_order_number: 'KP-2026-0042',
      p_order_access_secret: 'a'.repeat(64),
    });
    expect(host.textContent).toContain('KP-2026-0042');
    expect(host.textContent).toContain('pending_payment');
    expect(host.textContent).toContain('unpaid');
    expect(host.textContent).toContain('Sample tee — Large × 1');
    expect(host.textContent).toContain('KES 2450.00 each · line total KES 2450.00');

    const refresh = [...host.querySelectorAll('button')].find(button => button.textContent?.trim() === 'Refresh payment status');
    expect(refresh).toBeTruthy();
    await act(async () => {
      refresh?.dispatchEvent(new MouseEvent('click', { bubbles: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });

    expect(mocks.invoke).toHaveBeenCalledWith('paystack-payments', {
      body: {
        action: 'status',
        order_number: 'KP-2026-0042',
        order_access_secret: 'a'.repeat(64),
      },
    });
    expect(host.textContent).toContain('processing');
    expect(host.textContent).toContain('paid');
    expect(host.textContent).toContain('succeeded');
    expect(host.textContent).toContain('kp_redacted_guest_ref_42');
    expect(host.textContent).toContain('Inventory reservation: active');
    expect(host.textContent).toContain('KES 2450.00 each · line total KES 2450.00');
    expect(host.textContent).not.toContain('must-not-render@example.test');
    expect(host.textContent).not.toContain('must-not-render-secret');
    expect(host.textContent).not.toContain('must-not-render');
  });

  it('shows the immutable delivery charge and method without exposing the private address', async () => {
    mocks.rpc.mockImplementation(async (name: string) => {
      if (name === 'kp_guest_cart_get') return { data: [], error: null };
      if (name === 'kp_guest_order_lookup') return { data: [{
        ...order,
        currency: 'KES',
        merchandise_subtotal_minor: 245000,
        delivery_fee_minor: 35000,
        total_minor: 280000,
        delivery_method: 'delivery',
        delivery_location_snapshot: { address: { address_text: 'PRIVATE STREET 123', phone: '+254700000000' } },
      }], error: null };
      return { data: null, error: null };
    });

    await renderCart();
    await enterGuestCredentials();
    await act(async () => {
      host.querySelector('form')?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });

    expect(host.textContent).toContain('Delivery method: Delivery');
    expect(host.textContent).toContain('Merchandise subtotal: KES 2450.00');
    expect(host.textContent).toContain('Delivery fee: KES 350.00');
    expect(host.textContent).toContain('Total: KES 2800.00');
    expect(host.textContent).not.toContain('PRIVATE STREET 123');
    expect(host.textContent).not.toContain('+254700000000');
  });

  it('does not request payment status when the guest order reference and access key do not match', async () => {
    mocks.rpc.mockImplementation(async (name: string) => {
      if (name === 'kp_guest_cart_get') return { data: [], error: null };
      if (name === 'kp_guest_order_lookup') return { data: null, error: { message: 'order_access_denied' } };
      return { data: null, error: null };
    });

    await renderCart();
    await enterGuestCredentials();
    await act(async () => {
      host.querySelector('form')?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });

    expect(host.textContent).toContain('No order matched that reference and access key.');
    expect(host.textContent).not.toContain('KP-2026-0042');
    expect(host.querySelector('button')?.textContent).toContain('Find order');
    expect(mocks.invoke).not.toHaveBeenCalled();
  });

  it('explains an expired unpaid order after secure status refresh', async () => {
    mocks.invoke.mockResolvedValue({
      data: {
        order_status: 'expired',
        payment_status: 'unpaid',
        reservation_active: false,
        reservation_expires_at: '2026-12-27T06:20:00.000Z',
        attempts: [],
      },
      error: null,
    });

    await renderCart();
    await enterGuestCredentials();
    await act(async () => {
      host.querySelector('form')?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });
    const refresh = [...host.querySelectorAll('button')].find(button => button.textContent?.trim() === 'Refresh payment status');
    await act(async () => {
      refresh?.dispatchEvent(new MouseEvent('click', { bubbles: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });

    expect(host.textContent).toContain('expired');
    expect(host.textContent).toContain('Inventory reservation: not active');
    expect(host.textContent).toContain('stock reservation has been released');
    expect(host.textContent).toContain('Do not start a new payment');
    expect(host.textContent).toContain('manual reconciliation');
  });

  it('keeps the lookup usable and displays a safe message when status refresh fails', async () => {
    mocks.invoke.mockResolvedValue({ data: null, error: { message: 'function_unavailable' } });

    await renderCart();
    await enterGuestCredentials();
    await act(async () => {
      host.querySelector('form')?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });
    const refresh = [...host.querySelectorAll('button')].find(button => button.textContent?.trim() === 'Refresh payment status');
    await act(async () => {
      refresh?.dispatchEvent(new MouseEvent('click', { bubbles: true }));
      await new Promise(resolve => setTimeout(resolve, 0));
    });

    expect(host.textContent).toContain('Payment status could not be refreshed. Try again shortly.');
    expect(host.textContent).toContain('KP-2026-0042');
    expect(mocks.invoke).toHaveBeenCalledTimes(1);
  });
});
