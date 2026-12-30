import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';

type Profile = { id: string; display_name: string; avatar_path: string | null };
type SavedProduct = { product_id: string; created_at: string };
type Product = { id: string; name: string; slug: string; description: string; currency: string; base_price_minor: number; product_type: string; creator_id: string };
type Notice = { id: number; title: string; body: string; created_at: string; read_at: string | null };
type MemberOrderItem = { id: string; product_name_snapshot: string; variant_name_snapshot: string; quantity: number; unit_price_minor: number; merchandise_total_minor: number; currency: string };
type MemberOrder = { id: string; order_number: string; currency: string; merchandise_subtotal_minor: number; discount_total_minor: number; total_minor: number; delivery_method: string; status: string; payment_status: string; created_at: string; items?: MemberOrderItem[] };
type MemberFulfilment = { id:string; order_id:string; status:string; delivery_method:string; ready_at:string|null; completed_at:string|null };
type MemberHandoff = { id:string; order_id:string; handoff_type:string; status:string; proof_reference:string|null; created_at:string };

export default function MemberExperience() {
  const [loading, setLoading] = useState(true);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [saved, setSaved] = useState<Product[]>([]);
  const [notices, setNotices] = useState<Notice[]>([]);
  const [orders, setOrders] = useState<MemberOrder[]>([]);
  const [fulfilments,setFulfilments]=useState<MemberFulfilment[]>([]);
  const [handoffs,setHandoffs]=useState<MemberHandoff[]>([]);
  const [handoffProofs,setHandoffProofs]=useState<Record<string,string>>({});
  const [feedback, setFeedback] = useState('');
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    if (!supabase) { setLoading(false); setFeedback('Account services are not configured.'); return; }
    const { data: auth } = await supabase.auth.getUser();
    if (!auth.user) { setLoading(false); return; }
    setEmail(auth.user.email ?? '');
    const [profileResult, savedResult, noticeResult, orderResult] = await Promise.all([
      supabase.from('profiles').select('id,display_name,avatar_path').eq('id', auth.user.id).single(),
      supabase.from('member_saved_products').select('product_id,created_at').eq('user_id', auth.user.id).order('created_at', { ascending: false }),
      supabase.from('user_notifications').select('id,title,body,created_at,read_at').eq('user_id', auth.user.id).order('created_at', { ascending: false }).limit(20),
      supabase.from('kp_orders').select('id,order_number,currency,merchandise_subtotal_minor,discount_total_minor,total_minor,delivery_method,status,payment_status,created_at').eq('customer_user_id', auth.user.id).order('created_at', { ascending: false }).limit(25),
    ]);
    if (profileResult.error) setFeedback(profileResult.error.message);
    const p = profileResult.data as Profile | null;
    setProfile(p); setName(p?.display_name ?? '');
    setNotices((noticeResult.data ?? []) as Notice[]);
    if (orderResult.error) setFeedback(orderResult.error.message);
    const orderRows = (orderResult.data ?? []) as MemberOrder[];
    let orderItems: Array<MemberOrderItem & { order_id: string }> = [];
    if (orderRows.length) {
      const itemResult = await supabase.from('kp_order_items')
        .select('id,order_id,product_name_snapshot,variant_name_snapshot,quantity,unit_price_minor,merchandise_total_minor,currency')
        .in('order_id', orderRows.map(order => order.id))
        .order('created_at', { ascending: true });
      if (itemResult.error) setFeedback('Order item details are temporarily unavailable.');
      orderItems = (itemResult.data ?? []) as Array<MemberOrderItem & { order_id: string }>;
    }
    const itemsByOrder = new Map<string, MemberOrderItem[]>();
    for (const item of orderItems) {
      const current = itemsByOrder.get(item.order_id) ?? [];
      current.push(item);
      itemsByOrder.set(item.order_id, current);
    }
    setOrders(orderRows.map(order => ({ ...order, items: itemsByOrder.get(order.id) ?? [] })));
    if(orderRows.length){
      const [fulfilmentResult,handoffResult]=await Promise.all([
        supabase.from('kp_fulfilments').select('id,order_id,status,delivery_method,ready_at,completed_at')
          .in('order_id',orderRows.map(order=>order.id)).order('created_at',{ascending:false}),
        supabase.from('kp_fulfilment_handoffs').select('id,order_id,handoff_type,status,proof_reference,created_at')
          .in('order_id',orderRows.map(order=>order.id)).eq('to_customer_user_id',auth.user.id)
          .order('created_at',{ascending:false}),
      ]);
      setFulfilments((fulfilmentResult.data??[]) as MemberFulfilment[]);
      setHandoffs((handoffResult.data??[]) as MemberHandoff[]);
      if(fulfilmentResult.error||handoffResult.error)setFeedback('Some fulfilment updates are temporarily unavailable.');
    }else{setFulfilments([]);setHandoffs([]);}
    const rows = (savedResult.data ?? []) as SavedProduct[];
    if (rows.length) {
      const { data, error } = await supabase.from('products')
        .select('id,name,slug,description,currency,base_price_minor,product_type,creator_id')
        .in('id', rows.map(row => row.product_id)).eq('status', 'published');
      if (error) setFeedback(error.message);
      const byId = new Map(((data ?? []) as Product[]).map(product => [product.id, product]));
      setSaved(rows.flatMap(row => byId.has(row.product_id) ? [byId.get(row.product_id)!] : []));
    } else setSaved([]);
    setLoading(false);
  }, []);

  useEffect(() => { void load(); }, [load]);

  async function saveProfile(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !profile) return;
    const value = name.trim();
    if (!value || value.length > 80) { setFeedback('Display name must be between 1 and 80 characters.'); return; }
    setBusy(true);
    const { error } = await supabase.from('profiles').update({ display_name: value }).eq('id', profile.id);
    setBusy(false); setFeedback(error ? error.message : 'Your account profile has been updated.');
    if (!error) await load();
  }

  async function removeSaved(productId: string) {
    if (!supabase || !profile) return;
    const { error } = await supabase.from('member_saved_products').delete()
      .eq('user_id', profile.id).eq('product_id', productId);
    if (error) { setFeedback(error.message); return; }
    setSaved(items => items.filter(item => item.id !== productId));
    setFeedback('Product removed from your saved list.');
  }


  async function confirmCustomerHandoff(row:MemberHandoff){
    if(!supabase||busy)return;
    const proof=(handoffProofs[row.id]??'').trim();
    if(!proof){setFeedback('Enter the pickup or delivery confirmation reference.');return;}
    setBusy(true);setFeedback('');
    const {error}=await supabase.rpc('kp_confirm_fulfilment_handoff',{
      p_handoff_id:row.id,p_proof_reference:proof,p_request_id:crypto.randomUUID(),
    });
    setBusy(false);
    setFeedback(error?error.message:'Your order handoff has been confirmed.');
    if(!error)await load();
  }

  async function markRead(id: number) {
    if (!supabase) return;
    const { error } = await supabase.rpc('mark_notification_read', { notification_id: id });
    if (error) { setFeedback(error.message); return; }
    setNotices(items => items.map(item => item.id === id ? { ...item, read_at: new Date().toISOString() } : item));
  }

  if (loading) return <section className="member-section" aria-live="polite"><p className="eyebrow">YOUR ACCOUNT</p><h2>Loading your member space…</h2></section>;
  if (!profile) return <section className="member-section"><p className="eyebrow">YOUR ACCOUNT</p><h2>Member space unavailable</h2><p>Sign in again to access your account details and saved products.</p></section>;

  return <section className="member-section" id="member-space">
    <div className="section-heading"><div><p className="eyebrow">MEMBER EXPERIENCE</p><h2>Your space, <em>your discoveries.</em></h2></div><p>Manage your account, keep products you love close, and follow important account updates.</p></div>
    <div className="member-grid">
      <form className="member-card" onSubmit={saveProfile}>
        <p className="eyebrow">ACCOUNT PROFILE</p><h3>Personal details</h3>
        <label>Email address<input value={email} readOnly aria-label="Email address" /></label>
        <label>Display name<input value={name} onChange={event => setName(event.target.value)} maxLength={80} required /></label>
        <button className="primary-button" type="submit" disabled={busy}>{busy ? 'Saving…' : 'Save profile'}</button>
        <p className="member-note">Your email and password are managed by secure account authentication.</p>
      </form>
      <div className="member-card">
        <p className="eyebrow">SAVED PRODUCTS</p><h3>Your shortlist <span className="member-count">{saved.length}</span></h3>
        {saved.length ? <div className="saved-list">{saved.map(product => <article className="saved-item" key={product.id}>
          <div><strong>{product.name}</strong><p>{product.description || 'A product from the shared marketplace.'}</p><small>{product.currency} {(product.base_price_minor / 100).toFixed(2)} · {product.product_type}</small></div>
          <button className="portal-quiet-button" type="button" onClick={() => void removeSaved(product.id)}>Remove</button>
        </article>)}</div> : <p className="member-note">You have not saved any products yet. Save published products from the marketplace to build your shortlist.</p>}
      </div>
      <div className="member-card member-orders">
        <p className="eyebrow">ORDER HISTORY</p><h3>Your orders <span className="member-count">{orders.length}</span></h3>
        {orders.length ? <div className="saved-list">{orders.map(order => <article className="saved-item" key={order.id}>
          <div><strong>{order.order_number}</strong><p>{order.delivery_method === 'digital' ? 'Digital' : order.delivery_method === 'delivery' ? 'Delivery' : 'Pickup'} · {new Date(order.created_at).toLocaleString()}</p>
            <small>{order.payment_status.replaceAll('_', ' ')} · {order.status.replaceAll('_', ' ')}</small>
            {order.items?.length ? <ul className="member-order-items">{order.items.map(item => <li key={item.id}>
              {item.product_name_snapshot} — {item.variant_name_snapshot} × {item.quantity}
              <small>{item.currency} {(item.unit_price_minor / 100).toFixed(2)} each · line total {item.currency} {(item.merchandise_total_minor / 100).toFixed(2)}</small>
            </li>)}</ul> : <small>Item details are not available for this order.</small>}
            {order.status === 'expired' && order.payment_status !== 'paid' && <p className="form-feedback" role="status">This order expired and its stock reservation was released. Do not start a new payment. If you already paid, contact support for manual reconciliation.</p>}
            <div className="member-fulfilment-updates">
              {fulfilments.filter(row=>row.order_id===order.id).map(row=><p key={row.id} className="member-note">Fulfilment: <strong>{row.status.replaceAll('_',' ')}</strong>{row.ready_at?' · ready '+new Date(row.ready_at).toLocaleString():''}{row.completed_at?' · completed '+new Date(row.completed_at).toLocaleString():''}</p>)}
              {handoffs.filter(row=>row.order_id===order.id).map(row=><div className="member-notice" key={row.id}>
                <div><strong>{row.handoff_type.replaceAll('_',' ')} · {row.status}</strong><small>{new Date(row.created_at).toLocaleString()}</small></div>
                {row.status==='pending'&&<div className="member-handoff-confirm"><label>Pickup / delivery proof reference<input value={handoffProofs[row.id]??''} onChange={event=>setHandoffProofs(rows=>({...rows,[row.id]:event.target.value}))} required /></label><button className="portal-quiet-button" type="button" disabled={busy} onClick={()=>void confirmCustomerHandoff(row)}>Confirm received</button></div>}
              </div>)}
            </div>
            <p className="member-note">Payment confirmation is handled by the secure order service. This account page does not initiate or refresh payment verification.</p></div>
          <strong>{order.currency} {(order.total_minor / 100).toFixed(2)}</strong>
        </article>)}</div> : <p className="member-note">Orders placed through KREATIVE POD will appear here. Your order history is private to your signed-in account.</p>}
      </div>
      <div className="member-card member-notifications">
        <p className="eyebrow">ACCOUNT UPDATES</p><h3>Your notifications <span className="member-count">{notices.filter(item => !item.read_at).length} new</span></h3>
        {notices.length ? notices.map(item => <article className="member-notice" key={item.id}>
          <div><strong>{item.title}</strong><p>{item.body}</p><small>{new Date(item.created_at).toLocaleString()}</small></div>
          {!item.read_at && <button className="portal-quiet-button" type="button" onClick={() => void markRead(item.id)}>Mark read</button>}
        </article>) : <p className="member-note">Important account updates will appear here.</p>}
      </div>
    </div>
    {feedback && <p className="form-feedback" role="status">{feedback}</p>}
  </section>;
}
