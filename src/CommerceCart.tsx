import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';
import { getGuestCartCredential } from './lib/guestCart';
import { createGuestIdempotencyKey, createGuestSecret } from './lib/guestOrder';

type Variant = { id: string; name: string; price_minor: number };
type CartItem = { id: string; product_id: string; variant_id: string; quantity: number };
type Product = { id: string; name: string; currency: string; product_type: 'physical' | 'digital' };
type CartLine = CartItem & { product: Product; variant: Variant };
type GuestOrderAttempt = { secret: string; idempotencyKey: string };
type GuestOrderReceipt = { orderNumber: string; totalMinor: number; accessSecret: string; paymentIdempotencyKey: string };
type MemberOrderReceipt = { orderNumber: string; totalMinor: number; deliveryFeeMinor: number };
type DeliveryQuote = { id: string; feeMinor: number; expiresAt: string };

function announceCartChange() {
  window.dispatchEvent(new Event('kp-cart-updated'));
}

export function AddToCartButton({ productId }: { productId: string }) {
  const [variants, setVariants] = useState<Variant[]>([]);
  const [variantId, setVariantId] = useState('');
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');

  useEffect(() => {
    let active = true;
    async function loadVariants() {
      if (!supabase) { setLoading(false); return; }
      const { data, error } = await supabase.from('product_variants')
        .select('id,name,price_minor').eq('product_id', productId).eq('is_active', true).order('created_at');
      if (!active) return;
      if (error) setMessage('Product options could not be loaded.');
      const rows = (data ?? []) as Variant[];
      setVariants(rows);
      setVariantId(rows[0]?.id ?? '');
      setLoading(false);
    }
    void loadVariants();
    return () => { active = false; };
  }, [productId]);

  async function add() {
    if (!supabase) { setMessage('Cart services are not configured.'); return; }
    if (!variantId) { setMessage('No active product options are available.'); return; }
    setBusy(true); setMessage('');
    const { data: auth } = await supabase.auth.getUser();
    const guestToken = auth.user ? null : getGuestCartCredential();
    if (!auth.user && !guestToken) {
      setBusy(false);
      setMessage('This browser could not securely save a guest cart. Enable local storage and try again.');
      return;
    }
    const result = auth.user
      ? await supabase.rpc('kp_cart_add_item', {
          p_product_id: productId, p_variant_id: variantId, p_quantity: 1,
        })
      : await supabase.rpc('kp_guest_cart_add_item', {
          p_guest_token: guestToken, p_product_id: productId,
          p_variant_id: variantId, p_quantity: 1,
        });
    const { error } = result;
    setBusy(false);
    if (error) {
      setMessage(error.code === '42501' ? 'Sign in before adding products to your bag.' : error.message);
      return;
    }
    setMessage('Added to your bag.');
    announceCartChange();
  }

  if (!supabase) return <p className="cart-inline-note">Cart services are not configured.</p>;
  return <div className="cart-add-control">
    {variants.length > 1 && <label>Option
      <select value={variantId} onChange={event => setVariantId(event.target.value)} disabled={loading || busy}>
        {variants.map(variant => <option key={variant.id} value={variant.id}>{variant.name} · KES {(variant.price_minor / 100).toFixed(2)}</option>)}
      </select>
    </label>}
    {variants.length === 1 && <p className="cart-inline-note">{variants[0].name} · KES {(variants[0].price_minor / 100).toFixed(2)}</p>}
    <button className="primary-button" type="button" onClick={() => void add()} disabled={loading || busy || !variantId}>
      {loading ? 'Loading options…' : busy ? 'Adding…' : 'Add to bag'}
    </button>
    {message && <p className="cart-inline-note" role="status">{message}</p>}
    <p className="cart-inline-note">Adding to your bag does not reserve stock or place an order.</p>
  </div>;
}


const PAYSTACK_CHECKOUT_UI_ENABLED = import.meta.env.VITE_PAYSTACK_CHECKOUT_ENABLED === 'true';

function GuestOrderLookup({ onVerifyPayment, onInitializePayment, onRefreshStatus }: { onVerifyPayment: (orderNumber: string, secret: string) => void; onInitializePayment: (orderNumber: string, secret: string, idempotencyKey: string) => void; onRefreshStatus: (orderNumber: string, secret: string) => Promise<Record<string, unknown> | null> }) {
  const [paymentIdempotencyKey] = useState(() => createGuestIdempotencyKey());
  const [orderNumber, setOrderNumber] = useState('');
  const [accessSecret, setAccessSecret] = useState('');
  const [result, setResult] = useState<Record<string, unknown> | null>(null);
  const [guestHandoffs, setGuestHandoffs] = useState<Array<{ handoff_id: string; handoff_type: string; created_at: string }>>([]);
  const [handoffProof, setHandoffProof] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');

  async function lookup(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || busy) return;
    setBusy(true); setMessage(''); setResult(null); setGuestHandoffs([]);
    const { data, error } = await supabase.rpc('kp_guest_order_lookup', {
      p_order_number: orderNumber.trim(),
      p_order_access_secret: accessSecret.trim(),
    });
    setBusy(false);
    const row = Array.isArray(data) ? data[0] : data;
    if (error || !row) {
      setMessage('No order matched that reference and access key.');
      return;
    }
    setResult(row as Record<string, unknown>);
    if (row.payment_status === 'paid' && row.status !== 'expired') {
      const { data: handoffs, error: handoffError } = await supabase.rpc('kp_guest_list_pending_fulfilment_handoffs', {
        p_order_number: orderNumber.trim(), p_order_access_secret: accessSecret.trim(),
      });
      if (handoffError) setMessage('Order found. Pending collection handoffs could not be loaded yet.');
      else setGuestHandoffs((handoffs ?? []) as Array<{ handoff_id: string; handoff_type: string; created_at: string }>);
    }
  }

  async function confirmGuestHandoff(handoffId: string) {
    if (!supabase || busy) return;
    const proof = (handoffProof[handoffId] ?? '').trim();
    if (!proof) { setMessage('Enter the collection or delivery proof reference.'); return; }
    setBusy(true); setMessage('');
    const { error } = await supabase.rpc('kp_guest_confirm_fulfilment_handoff', {
      p_order_number: orderNumber.trim(), p_order_access_secret: accessSecret.trim(),
      p_handoff_id: handoffId, p_proof_reference: proof, p_request_id: crypto.randomUUID(),
    });
    setBusy(false);
    if (error) { setMessage(error.message); return; }
    setMessage('Collection or delivery confirmed.');
    setGuestHandoffs(rows => rows.filter(row => row.handoff_id !== handoffId));
    await refreshStatus();
  }

  async function refreshStatus() {
    if (busy) return;
    setBusy(true); setMessage("");
    const status = await onRefreshStatus(orderNumber.trim(), accessSecret.trim());
    setBusy(false);
    if (!status) { setMessage("Payment status could not be refreshed. Try again shortly."); return; }
    setResult(current => current ? { ...current, ...status, status: status.order_status ?? current.status } : status);
  }

  return <div className="guest-order-lookup">
    <h3>Look up a guest order</h3>
    <form onSubmit={event => void lookup(event)}>
      <label>Order reference<input required value={orderNumber} onChange={event => setOrderNumber(event.target.value)} autoComplete="off" /></label>
      <label>Private order access key<input required minLength={64} maxLength={64} value={accessSecret} onChange={event => setAccessSecret(event.target.value)} autoComplete="off" /></label>
      <button className="primary-button" type="submit" disabled={busy}>{busy ? 'Looking up…' : 'Find order'}</button>
    </form>
    {message && <p className="form-feedback" role="status">{message}</p>}
    {result && <div className="guest-order-lookup-result" aria-live="polite">
      <p><strong>{String(result.order_number)}</strong> · {String(result.status)} · {String(result.payment_status)}</p>
      <p>Delivery method: {result.delivery_method === 'delivery' ? 'Delivery' : 'Pickup'}</p>
      <p>Merchandise subtotal: {String(result.currency || 'KES')} {(Number(result.merchandise_subtotal_minor) / 100).toFixed(2)}</p>
      <p>Delivery fee: {String(result.currency || 'KES')} {(Number(result.delivery_fee_minor ?? 0) / 100).toFixed(2)}</p>
      <p>Total: {String(result.currency || 'KES')} {(Number(result.total_minor) / 100).toFixed(2)}</p>
      <button type="button" disabled={busy} onClick={() => void refreshStatus()}>{busy ? "Refreshing…" : "Refresh payment status"}</button>
      {PAYSTACK_CHECKOUT_UI_ENABLED && result.payment_status !== 'paid' && result.status !== 'expired' && <button className="primary-button" type="button" onClick={() => onInitializePayment(orderNumber.trim(), accessSecret.trim(), paymentIdempotencyKey)}>Continue to Paystack test checkout</button>}
      {PAYSTACK_CHECKOUT_UI_ENABLED && result.payment_status !== 'paid' && <button type="button" onClick={() => onVerifyPayment(orderNumber.trim(), accessSecret.trim())}>Verify Paystack payment status</button>}
      {guestHandoffs.map(handoff => <div className="guest-handoff-confirmation" key={handoff.handoff_id}>
        <p><strong>{handoff.handoff_type === 'pickup' ? 'Pickup ready for confirmation' : 'Delivery ready for confirmation'}</strong></p>
        <label>Collection or delivery proof reference<input required value={handoffProof[handoff.handoff_id] ?? ''} onChange={event => setHandoffProof(rows => ({ ...rows, [handoff.handoff_id]: event.target.value }))} /></label>
        <button className="primary-button" type="button" disabled={busy} onClick={() => void confirmGuestHandoff(handoff.handoff_id)}>{busy ? 'Confirming…' : 'Confirm received'}</button>
      </div>)}
      {Array.isArray(result.attempts) && result.attempts.map((attempt, index) => { const item = attempt as Record<string, unknown>; return <p key={index}>Payment attempt: {String(item.status)} · reference {String(item.provider_reference)}{item.verified_at ? " · verified " + new Date(String(item.verified_at)).toLocaleString() : ""}</p>; })}
      {typeof result.reservation_active === "boolean" && <p>Inventory reservation: {result.reservation_active ? "active" : "not active"}{result.reservation_expires_at ? " · expires " + new Date(String(result.reservation_expires_at)).toLocaleString() : ""}</p>}
      {result.status === 'expired' && result.payment_status !== 'paid' && <p className="form-feedback" role="status">This order has expired and its stock reservation has been released. Do not start a new payment. If you already paid, verify the payment status and contact support for manual reconciliation.</p>}
      {Array.isArray(result.items) && result.items.map((item, index) => {
        const line = item as Record<string, unknown>;
        const currency = typeof line.currency === 'string' ? line.currency : 'KES';
        const unitPrice = Number(line.unit_price_minor);
        const lineTotal = Number(line.line_total_minor);
        return <p key={index}>{String(line.product_name)} — {String(line.variant_name)} × {String(line.quantity)}
          {Number.isFinite(unitPrice) && Number.isFinite(lineTotal) && <small className="guest-order-item-prices">{currency} {(unitPrice / 100).toFixed(2)} each · line total {currency} {(lineTotal / 100).toFixed(2)}</small>}
        </p>;
      })}
    </div>}
  </div>;
}

export default function CartPanel({ onCountChange }: { onCountChange?: (count: number) => void }) {
  const [lines, setLines] = useState<CartLine[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyItem, setBusyItem] = useState('');
  const [message, setMessage] = useState('');
  const [guestMode, setGuestMode] = useState(false);
  const [guestName, setGuestName] = useState('');
  const [guestEmail, setGuestEmail] = useState('');
  const [guestPhone, setGuestPhone] = useState('');
  const [guestAttempt, setGuestAttempt] = useState<GuestOrderAttempt | null>(null);
  const [guestReceipt, setGuestReceipt] = useState<GuestOrderReceipt | null>(null);
  const [memberReceipt, setMemberReceipt] = useState<MemberOrderReceipt | null>(null);
  const [memberOrderIdempotencyKey, setMemberOrderIdempotencyKey] = useState('');
  const [memberDeliveryIdempotencyKey, setMemberDeliveryIdempotencyKey] = useState('');
  const [placingMemberOrder, setPlacingMemberOrder] = useState(false);
  const [placingOrder, setPlacingOrder] = useState(false);
  const [paymentBusy, setPaymentBusy] = useState(false);
  const [paymentMessage, setPaymentMessage] = useState('');
  const [deliveryRecipient, setDeliveryRecipient] = useState('');
  const [deliveryPhone, setDeliveryPhone] = useState('');
  const [deliveryAddress, setDeliveryAddress] = useState('');
  const [deliveryTown, setDeliveryTown] = useState('');
  const [deliveryCounty, setDeliveryCounty] = useState('');
  const [deliveryInstructions, setDeliveryInstructions] = useState('');
  const [deliveryQuote, setDeliveryQuote] = useState<DeliveryQuote | null>(null);
  const [deliveryBusy, setDeliveryBusy] = useState(false);
  const [deliveryAttempt, setDeliveryAttempt] = useState<GuestOrderAttempt | null>(null);

  const load = useCallback(async () => {
    if (!supabase) { setLoading(false); setLines([]); onCountChange?.(0); return; }
    const { data: auth } = await supabase.auth.getUser();
    if (!auth.user) {
      setGuestMode(true);
      const guestToken = getGuestCartCredential();
      if (!guestToken) { setLines([]); setLoading(false); onCountChange?.(0); return; }
      const { data, error } = await supabase.rpc('kp_guest_cart_get', { p_guest_token: guestToken });
      if (error || !data?.length) { setLines([]); setLoading(false); onCountChange?.(0); return; }
      const guestLines: CartLine[] = data.map((row: {
        cart_item_id: string; product_id: string; product_name: string;
        product_type: 'physical' | 'digital'; variant_id: string;
        variant_name: string; price_minor: number; currency: string; quantity: number;
      }) => ({
        id: row.cart_item_id, product_id: row.product_id, variant_id: row.variant_id,
        quantity: row.quantity,
        product: { id: row.product_id, name: row.product_name, currency: row.currency, product_type: row.product_type },
        variant: { id: row.variant_id, name: row.variant_name, price_minor: row.price_minor },
      }));
      setLines(guestLines);
      onCountChange?.(guestLines.reduce((sum, row) => sum + row.quantity, 0));
      setLoading(false);
      return;
    }
    setGuestMode(false);
    const { data: cart, error: cartError } = await supabase.from('kp_carts')
      .select('id').eq('customer_user_id', auth.user.id).eq('status', 'active').maybeSingle();
    if (cartError || !cart) { setLines([]); setLoading(false); onCountChange?.(0); return; }
    const { data: items, error: itemError } = await supabase.from('kp_cart_items')
      .select('id,product_id,variant_id,quantity').eq('cart_id', cart.id).order('created_at');
    if (itemError || !items?.length) { setLines([]); setLoading(false); onCountChange?.(0); return; }
    const rows = items as CartItem[];
    const [productsResult, variantsResult] = await Promise.all([
      supabase.from('products').select('id,name,currency,product_type').in('id', [...new Set(rows.map(row => row.product_id))]),
      supabase.from('product_variants').select('id,name,price_minor').in('id', [...new Set(rows.map(row => row.variant_id))]),
    ]);
    const products = new Map(((productsResult.data ?? []) as Product[]).map(row => [row.id, row]));
    const variants = new Map(((variantsResult.data ?? []) as Variant[]).map(row => [row.id, row]));
    const hydrated = rows.flatMap(row => {
      const product = products.get(row.product_id);
      const variant = variants.get(row.variant_id);
      return product && variant ? [{ ...row, product, variant }] : [];
    });
    setLines(hydrated);
    onCountChange?.(hydrated.reduce((sum, row) => sum + row.quantity, 0));
    setLoading(false);
  }, [onCountChange]);

  useEffect(() => {
    void load();
    const refresh = () => { setLoading(true); void load(); };
    window.addEventListener('kp-cart-updated', refresh);
    return () => window.removeEventListener('kp-cart-updated', refresh);
  }, [load]);

  async function setQuantity(itemId: string, quantity: number) {
    if (!supabase) return;
    setBusyItem(itemId); setMessage('');
    const { data: auth } = await supabase.auth.getUser();
    const guestToken = auth.user ? null : getGuestCartCredential();
    const result = auth.user
      ? await supabase.rpc('kp_cart_set_quantity', { p_cart_item_id: itemId, p_quantity: quantity })
      : guestToken
        ? await supabase.rpc('kp_guest_cart_set_quantity', { p_guest_token: guestToken, p_cart_item_id: itemId, p_quantity: quantity })
        : { error: new Error('Guest cart credential is unavailable.') };
    const { error } = result;
    setBusyItem('');
    if (error) { setMessage(error.message); return; }
    await load();
  }

  async function remove(itemId: string) {
    if (!supabase) return;
    setBusyItem(itemId); setMessage('');
    const { data: auth } = await supabase.auth.getUser();
    const guestToken = auth.user ? null : getGuestCartCredential();
    const result = auth.user
      ? await supabase.rpc('kp_cart_remove_item', { p_cart_item_id: itemId })
      : guestToken
        ? await supabase.rpc('kp_guest_cart_remove_item', { p_guest_token: guestToken, p_cart_item_id: itemId })
        : { error: new Error('Guest cart credential is unavailable.') };
    const { error } = result;
    setBusyItem('');
    if (error) { setMessage(error.message); return; }
    await load();
  }

  async function placeMemberPickupOrder(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || placingMemberOrder || guestMode) return;
    if (lines.some(line => line.product.product_type !== 'physical')) {
      setMessage('Signed-in pickup orders currently support physical products only.');
      return;
    }
    const idempotencyKey = memberOrderIdempotencyKey || createGuestIdempotencyKey();
    setMemberOrderIdempotencyKey(idempotencyKey);
    setPlacingMemberOrder(true);
    setMessage('');
    const { data, error } = await supabase.rpc('kp_order_create_pickup', {
      p_idempotency_key: idempotencyKey,
    });
    setPlacingMemberOrder(false);
    if (error) {
      setMessage(error.message || 'Your order could not be placed. Please retry.');
      return;
    }
    const row = Array.isArray(data) ? data[0] : data;
    if (!row?.order_number || row.total_minor == null) {
      setMessage('The order response could not be verified. Refresh your bag before retrying.');
      return;
    }
    setMemberReceipt({ orderNumber: row.order_number, totalMinor: Number(row.total_minor), deliveryFeeMinor: 0 });
    setMemberOrderIdempotencyKey('');
    setLines([]);
    onCountChange?.(0);
    setMessage('');
  }

  async function requestMemberDeliveryQuote(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || guestMode || deliveryBusy) return;
    setDeliveryBusy(true); setMessage(''); setDeliveryQuote(null);
    const { data, error } = await supabase.rpc('kp_member_delivery_quote', {
      p_recipient_name: deliveryRecipient, p_phone: deliveryPhone,
      p_address_text: deliveryAddress, p_town: deliveryTown, p_county: deliveryCounty,
      p_delivery_instructions: deliveryInstructions || null,
    });
    setDeliveryBusy(false);
    const row = Array.isArray(data) ? data[0] : data;
    if (error || !row?.quote_id) { setMessage(error?.message || 'A delivery quote could not be issued for this address.'); return; }
    setDeliveryQuote({ id: row.quote_id, feeMinor: Number(row.delivery_fee_minor), expiresAt: row.expires_at });
    setMemberDeliveryIdempotencyKey('');
  }

  async function placeMemberDeliveryOrder(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || guestMode || deliveryBusy || !deliveryQuote) return;
    const idempotencyKey = memberDeliveryIdempotencyKey || createGuestIdempotencyKey();
    setMemberDeliveryIdempotencyKey(idempotencyKey);
    setDeliveryBusy(true); setMessage('');
    const { data, error } = await supabase.rpc('kp_member_order_create_delivery', {
      p_delivery_quote_id: deliveryQuote.id, p_idempotency_key: idempotencyKey,
    });
    setDeliveryBusy(false);
    if (error) { setMessage(error.message || 'Your delivery order could not be placed. Request a fresh quote and retry.'); return; }
    const row = Array.isArray(data) ? data[0] : data;
    if (!row?.order_number || row.total_minor == null) { setMessage('The delivery order response could not be verified. Refresh your bag before retrying.'); return; }
    setMemberReceipt({ orderNumber: row.order_number, totalMinor: Number(row.total_minor), deliveryFeeMinor: Number(row.delivery_fee_minor) });
    setMemberDeliveryIdempotencyKey(''); setDeliveryQuote(null); setLines([]); onCountChange?.(0); setMessage('');
  }

  async function placeGuestOrder(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || placingOrder || !guestMode) return;
    if (lines.some(line => line.product.product_type !== 'physical')) {
      setMessage('Guest pickup orders currently support physical products only.');
      return;
    }
    const guestToken = getGuestCartCredential();
    if (!guestToken) { setMessage('Guest cart credential is unavailable in this browser.'); return; }
    const attempt = guestAttempt ?? {
      secret: createGuestSecret(),
      idempotencyKey: createGuestIdempotencyKey(),
    };
    setGuestAttempt(attempt);
    setPlacingOrder(true);
    setMessage('');
    const { data, error } = await supabase.rpc('kp_guest_order_create_pickup', {
      p_guest_cart_token: guestToken,
      p_order_access_secret: attempt.secret,
      p_idempotency_key: attempt.idempotencyKey,
      p_contact_name: guestName,
      p_email: guestEmail,
      p_phone: guestPhone || null,
    });
    setPlacingOrder(false);
    if (error) { setMessage(error.message || 'Your order could not be placed. Please retry.'); return; }
    const row = Array.isArray(data) ? data[0] : data;
    if (!row?.order_number || !row?.total_minor) {
      setMessage('The order response could not be verified. Use your cart and try again.');
      return;
    }
    setGuestReceipt({
      orderNumber: row.order_number,
      totalMinor: Number(row.total_minor),
      accessSecret: row.order_access_secret || attempt.secret,
      paymentIdempotencyKey: createGuestIdempotencyKey(),
    });
    setGuestAttempt(null);
    setLines([]);
    onCountChange?.(0);
    setMessage('');
  }

  async function requestDeliveryQuote(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !guestMode || deliveryBusy) return;
    const guestToken = getGuestCartCredential();
    if (!guestToken) { setMessage('Guest cart credential is unavailable in this browser.'); return; }
    setDeliveryBusy(true); setMessage(''); setDeliveryQuote(null);
    const { data, error } = await supabase.rpc('kp_guest_delivery_quote', {
      p_guest_cart_token: guestToken,
      p_recipient_name: deliveryRecipient,
      p_phone: deliveryPhone,
      p_address_text: deliveryAddress,
      p_town: deliveryTown,
      p_county: deliveryCounty,
      p_delivery_instructions: deliveryInstructions || null,
    });
    setDeliveryBusy(false);
    const row = Array.isArray(data) ? data[0] : data;
    if (error || !row?.quote_id) {
      setMessage(error?.message || 'A delivery quote could not be issued for this address.');
      return;
    }
    setDeliveryQuote({ id: row.quote_id, feeMinor: Number(row.delivery_fee_minor), expiresAt: row.expires_at });
    setDeliveryAttempt(null);
  }

  async function placeGuestDeliveryOrder(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !guestMode || deliveryBusy || !deliveryQuote) return;
    const guestToken = getGuestCartCredential();
    if (!guestToken) { setMessage('Guest cart credential is unavailable in this browser.'); return; }
    const attempt = deliveryAttempt ?? {
      secret: createGuestSecret(),
      idempotencyKey: createGuestIdempotencyKey(),
    };
    setDeliveryAttempt(attempt);
    setDeliveryBusy(true); setMessage('');
    const { data, error } = await supabase.rpc('kp_guest_order_create_delivery', {
      p_guest_cart_token: guestToken,
      p_delivery_quote_id: deliveryQuote.id,
      p_order_access_secret: attempt.secret,
      p_idempotency_key: attempt.idempotencyKey,
      p_contact_name: guestName,
      p_email: guestEmail,
      p_phone: guestPhone || null,
    });
    setDeliveryBusy(false);
    if (error) { setMessage(error.message || 'Your delivery order could not be placed.'); return; }
    const row = Array.isArray(data) ? data[0] : data;
    if (!row?.order_number || row.total_minor == null) {
      setMessage('The delivery order response could not be verified. Retry from your cart.');
      return;
    }
    setGuestReceipt({
      orderNumber: row.order_number,
      totalMinor: Number(row.total_minor),
      accessSecret: row.order_access_secret || attempt.secret,
      paymentIdempotencyKey: createGuestIdempotencyKey(),
    });
    setDeliveryAttempt(null);
    setDeliveryQuote(null);
    setLines([]);
    onCountChange?.(0);
    setMessage('');
  }

  async function runGuestPaymentAction(action: 'initialize' | 'verify' | 'status', orderNumber: string, accessSecret: string, idempotencyKey?: string): Promise<Record<string, unknown> | null> {
    if (!supabase || paymentBusy) return null;
    setPaymentBusy(true); setPaymentMessage('');
    const { data, error } = await supabase.functions.invoke('paystack-payments', {
      body: { action, order_number: orderNumber, order_access_secret: accessSecret,
        ...(action === 'initialize' ? { idempotency_key: idempotencyKey } : {}), },
    });
    setPaymentBusy(false);
    if (error || !data) { setPaymentMessage('Payment status is unavailable right now. No payment action was taken.'); return null; }
    if (action === 'status') return data as Record<string, unknown>;
    if (action === 'verify') { setPaymentMessage('Verified Paystack payment status: ' + String(data.payment_status ?? 'pending') + '.'); return null; }
    try {
      const checkout = new URL(String(data.authorization_url));
      if (checkout.origin !== 'https://checkout.paystack.com') throw new Error('Invalid checkout destination');
      window.location.assign(checkout.toString());
    } catch { setPaymentMessage('A trusted Paystack checkout link was not returned. Your order remains unpaid.'); }
    return null;
  }
  const total = lines.reduce((sum, line) => sum + line.variant.price_minor * line.quantity, 0);

  return <section className="cart-panel" id="cart" aria-labelledby="cart-title">
    <div className="section-heading"><div><p className="eyebrow">YOUR BAG</p><h2 id="cart-title">A few good <em>choices.</em></h2></div><p>Your bag stays in this browser or signed-in account. Stock is checked again before checkout.</p></div>
    {!supabase ? <p className="cart-empty">Connect the KREATIVE POD account service to use your bag.</p>
      : loading ? <p className="cart-empty" aria-live="polite">Loading your bag…</p>
      : lines.length ? <>
        <div className="cart-lines">{lines.map(line => <article className="cart-line" key={line.id}>
          <div className="cart-line-copy"><strong>{line.product.name}</strong><span>{line.variant.name} · {line.product.product_type === 'digital' ? 'Digital' : 'Physical'}</span><small>KES {(line.variant.price_minor / 100).toFixed(2)} each</small></div>
          <div className="cart-line-actions">
            <button type="button" aria-label={`Decrease ${line.product.name} quantity`} disabled={busyItem === line.id || line.quantity <= 1} onClick={() => void setQuantity(line.id, line.quantity - 1)}>−</button>
            <span>{line.quantity}</span>
            <button type="button" aria-label={`Increase ${line.product.name} quantity`} disabled={busyItem === line.id || line.quantity >= 100} onClick={() => void setQuantity(line.id, line.quantity + 1)}>+</button>
            <button className="cart-remove" type="button" disabled={busyItem === line.id} onClick={() => void remove(line.id)}>Remove</button>
          </div>
          <strong className="cart-line-total">KES {((line.variant.price_minor * line.quantity) / 100).toFixed(2)}</strong>
        </article>)}</div>
        <div className="cart-total"><span>Merchandise subtotal</span><strong>KES {(total / 100).toFixed(2)}</strong></div>
        {!guestMode ? lines.every(line => line.product.product_type === 'physical')
          ? <>
            <form className="guest-order-form" onSubmit={event => void placeMemberPickupOrder(event)}>
              <h3>Place a pickup order</h3>
              <p className="cart-inline-note">Your order will be placed using your signed-in account. Stock is reserved for up to 20 minutes. The order remains unpaid; no payment or fulfilment is initiated.</p>
              <button className="primary-button" type="submit" disabled={placingMemberOrder}>{placingMemberOrder ? 'Placing order…' : 'Place unpaid pickup order'}</button>
            </form>
            <form className="guest-order-form" onSubmit={event => void requestMemberDeliveryQuote(event)}>
              <h3>Delivery to your address</h3>
              <p className="cart-inline-note">Your address is kept in a private account-bound quote and order snapshot. The delivery fee is calculated from the active server-side county and town rate.</p>
              <label>Recipient name<input required minLength={2} maxLength={160} autoComplete="name" value={deliveryRecipient} onChange={event => { setDeliveryRecipient(event.target.value); setDeliveryQuote(null); setMemberDeliveryIdempotencyKey(''); }} /></label>
              <label>Delivery phone<input required type="tel" maxLength={24} autoComplete="tel" value={deliveryPhone} onChange={event => { setDeliveryPhone(event.target.value); setDeliveryQuote(null); setMemberDeliveryIdempotencyKey(''); }} /></label>
              <label>Street, building, estate or landmark<input required minLength={5} maxLength={500} value={deliveryAddress} onChange={event => { setDeliveryAddress(event.target.value); setDeliveryQuote(null); setMemberDeliveryIdempotencyKey(''); }} /></label>
              <label>Town<input required minLength={2} maxLength={120} value={deliveryTown} onChange={event => { setDeliveryTown(event.target.value); setDeliveryQuote(null); setMemberDeliveryIdempotencyKey(''); }} /></label>
              <label>County<input required minLength={2} maxLength={120} value={deliveryCounty} onChange={event => { setDeliveryCounty(event.target.value); setDeliveryQuote(null); setMemberDeliveryIdempotencyKey(''); }} /></label>
              <label>Delivery instructions (optional)<textarea maxLength={1000} value={deliveryInstructions} onChange={event => { setDeliveryInstructions(event.target.value); setDeliveryQuote(null); setMemberDeliveryIdempotencyKey(''); }} /></label>
              <button className="primary-button" type="submit" disabled={deliveryBusy}>{deliveryBusy ? 'Getting quote…' : 'Get delivery quote'}</button>
              {deliveryQuote && <div className="delivery-quote-summary" role="status">
                <p>Delivery fee: <strong>KES {(deliveryQuote.feeMinor / 100).toFixed(2)}</strong></p>
                <p>Order total: <strong>KES {((total + deliveryQuote.feeMinor) / 100).toFixed(2)}</strong></p>
                <small>Quote expires {new Date(deliveryQuote.expiresAt).toLocaleString()}.</small>
              </div>}
            </form>
            <form className="guest-order-form" onSubmit={event => void placeMemberDeliveryOrder(event)}>
              <h3>Confirm delivery order</h3>
              <p className="cart-inline-note">Your order is linked to your signed-in account. The accepted address and rate are retained as a private immutable snapshot. Stock is reserved for up to 20 minutes. Payment remains unpaid; no payment or fulfilment is initiated.</p>
              <button className="primary-button" type="submit" disabled={!deliveryQuote || deliveryBusy}>{deliveryBusy ? 'Placing order…' : 'Place unpaid delivery order'}</button>
            </form>
          </>
          : <p className="cart-inline-note">Signed-in checkout currently supports physical products only.</p>
          : lines.every(line => line.product.product_type === 'physical') ? <><form className="guest-order-form" onSubmit={event => void placeGuestOrder(event)}>
          <h3>Place a pickup order</h3>
          <p className="cart-inline-note">Your order will be recorded as unpaid. Stock is reserved for up to 20 minutes. No payment is collected.</p>
          <label>Full name<input required minLength={2} maxLength={120} autoComplete="name" value={guestName} onChange={event => setGuestName(event.target.value)} /></label>
          <label>Email address<input required type="email" maxLength={254} autoComplete="email" value={guestEmail} onChange={event => setGuestEmail(event.target.value)} /></label>
          <label>Phone number<input required type="tel" minLength={7} maxLength={32} autoComplete="tel" value={guestPhone} onChange={event => setGuestPhone(event.target.value)} /></label>
          <button className="primary-button" type="submit" disabled={placingOrder}>{placingOrder ? 'Placing order…' : 'Place unpaid pickup order'}</button>
        </form>
        <form className="guest-order-form" onSubmit={event => void requestDeliveryQuote(event)}>
          <h3>Delivery to your address</h3>
          <p className="cart-inline-note">Enter a Kenyan delivery address to request a server-priced quote. Delivery is available only where an active service-zone rate is configured.</p>
          <label>Recipient name<input required minLength={2} maxLength={160} autoComplete="name" value={deliveryRecipient} onChange={event => { setDeliveryRecipient(event.target.value); setDeliveryQuote(null); }} /></label>
          <label>Delivery phone<input required type="tel" maxLength={24} autoComplete="tel" value={deliveryPhone} onChange={event => { setDeliveryPhone(event.target.value); setDeliveryQuote(null); }} /></label>
          <label>Street, building, estate or landmark<input required minLength={5} maxLength={500} value={deliveryAddress} onChange={event => { setDeliveryAddress(event.target.value); setDeliveryQuote(null); }} /></label>
          <label>Town<input required minLength={2} maxLength={120} value={deliveryTown} onChange={event => { setDeliveryTown(event.target.value); setDeliveryQuote(null); }} /></label>
          <label>County<input required minLength={2} maxLength={120} value={deliveryCounty} onChange={event => { setDeliveryCounty(event.target.value); setDeliveryQuote(null); }} /></label>
          <label>Delivery instructions (optional)<textarea maxLength={1000} value={deliveryInstructions} onChange={event => { setDeliveryInstructions(event.target.value); setDeliveryQuote(null); }} /></label>
          <button className="primary-button" type="submit" disabled={deliveryBusy}>{deliveryBusy ? 'Getting quote…' : 'Get delivery quote'}</button>
          {deliveryQuote && <div className="delivery-quote-summary" role="status">
            <p>Delivery fee: <strong>KES {(deliveryQuote.feeMinor / 100).toFixed(2)}</strong></p>
            <p>Order total: <strong>KES {((total + deliveryQuote.feeMinor) / 100).toFixed(2)}</strong></p>
            <small>Quote expires {new Date(deliveryQuote.expiresAt).toLocaleString()}.</small>
            <button className="primary-button" type="button" disabled={deliveryBusy} onClick={() => {
              const form = document.getElementById('guest-delivery-place-form') as HTMLFormElement | null;
              form?.requestSubmit();
            }}>Continue to delivery order</button>
          </div>}
        </form>
        <form id="guest-delivery-place-form" className="guest-order-form" onSubmit={event => void placeGuestDeliveryOrder(event)}>
          <h3>Confirm delivery order</h3>
          <label>Contact name<input required minLength={2} maxLength={120} autoComplete="name" value={guestName} onChange={event => setGuestName(event.target.value)} /></label>
          <label>Contact email<input required type="email" maxLength={254} autoComplete="email" value={guestEmail} onChange={event => setGuestEmail(event.target.value)} /></label>
          <label>Contact phone<input required type="tel" minLength={7} maxLength={32} autoComplete="tel" value={guestPhone} onChange={event => setGuestPhone(event.target.value)} /></label>
          <p className="cart-inline-note">The order remains unpaid. Stock is reserved for up to 20 minutes after successful order placement. No payment or fulfilment is initiated.</p>
          <button className="primary-button" type="submit" disabled={!deliveryQuote || deliveryBusy}>{deliveryBusy ? 'Placing order…' : 'Place unpaid delivery order'}</button>
        </form></> : <button className="primary-button cart-checkout-disabled" type="button" disabled>Checkout is not yet available</button>}
        <p className="cart-inline-note">Your bag does not reserve inventory. Order placement does not initiate payment, fulfilment or payout.</p>
      </> : <p className="cart-empty">Your bag is empty. Add a product from the marketplace to get started.</p>}
    <GuestOrderLookup onVerifyPayment={(orderNumber, secret) => void runGuestPaymentAction('verify', orderNumber, secret)} onInitializePayment={(orderNumber, secret, key) => void runGuestPaymentAction('initialize', orderNumber, secret, key)} onRefreshStatus={(orderNumber, secret) => runGuestPaymentAction('status', orderNumber, secret)} />
    {memberReceipt && <div className="guest-order-receipt" role="status">
      <h3>Order placed</h3>
      <p>Order reference: <strong>{memberReceipt.orderNumber}</strong></p>
      <p>Delivery fee: <strong>KES {(memberReceipt.deliveryFeeMinor / 100).toFixed(2)}</strong></p>
      <p>Total due: <strong>KES {(memberReceipt.totalMinor / 100).toFixed(2)}</strong></p>
      <p>Payment status: <strong>Unpaid</strong></p>
      <p>This order is linked to your signed-in account. You can find it in your order history. No payment or fulfilment has been initiated.</p>
    </div>}
    {guestReceipt && <div className="guest-order-receipt" role="status"><h3>Order placed</h3><p>Order reference: <strong>{guestReceipt.orderNumber}</strong></p><p>Total due: <strong>KES {(guestReceipt.totalMinor / 100).toFixed(2)}</strong></p><p>Payment status: <strong>Unpaid</strong></p><p>Save this private order access key. You will need both it and your order reference to look up this order.</p><code>{guestReceipt.accessSecret}</code><button type="button" onClick={() => { void navigator.clipboard?.writeText(guestReceipt.accessSecret); }}>Copy access key</button>{PAYSTACK_CHECKOUT_UI_ENABLED ? <><button className="primary-button" type="button" disabled={paymentBusy} onClick={() => void runGuestPaymentAction('initialize', guestReceipt.orderNumber, guestReceipt.accessSecret, guestReceipt.paymentIdempotencyKey)}>{paymentBusy ? 'Preparing checkout…' : 'Continue to Paystack test checkout'}</button><button type="button" disabled={paymentBusy} onClick={() => void runGuestPaymentAction('verify', guestReceipt.orderNumber, guestReceipt.accessSecret)}>Verify payment status</button></> : <p className="cart-inline-note">Paystack checkout is disabled. This order remains unpaid; no payment can be taken.</p>}</div>}
    {paymentMessage && <p className="form-feedback" role="status">{paymentMessage}</p>}
    {message && <p className="form-feedback" role="status">{message}</p>}
  </section>;
}
