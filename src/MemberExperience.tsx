import { useEffect, useState } from 'react';
import { supabase } from './lib/supabase';

export default function MemberExperience() {
  const [loading, setLoading] = useState(true);
  const [email, setEmail] = useState('');
  const [userId, setUserId] = useState('');

  useEffect(() => {
    let active = true;
    async function loadAccount() {
      if (!supabase) { if (active) setLoading(false); return; }
      const { data, error } = await supabase.auth.getUser();
      if (!active) return;
      if (!error && data.user) { setUserId(data.user.id); setEmail(data.user.email ?? ''); }
      setLoading(false);
    }
    void loadAccount();
    return () => { active = false; };
  }, []);

  if (loading) return <section className="member-section" aria-live="polite"><p className="eyebrow">YOUR ACCOUNT</p><h2>Loading your account…</h2></section>;
  if (!userId) return <section className="member-section"><p className="eyebrow">YOUR ACCOUNT</p><h2>Sign in to continue</h2><p>Your private member information is available after authentication.</p></section>;

  return <section className="member-section" id="member-space">
    <div className="section-heading"><div><p className="eyebrow">MEMBER EXPERIENCE</p><h2>Your account <em>space.</em></h2></div>
      <p>Your signed-in account is active. Marketplace member features are being connected to verified hosted tables.</p></div>
    <div className="member-grid">
      <div className="member-card"><p className="eyebrow">ACCOUNT AUTHENTICATION</p><h3>Signed in</h3>
        <label>Email address<input value={email} readOnly aria-label="Email address" /></label>
        <small>Account credentials and session security are managed by Supabase Authentication.</small></div>
      <div className="member-card"><p className="eyebrow">SAVED PRODUCTS</p><h3>Shortlist temporarily unavailable</h3>
        <p className="member-note">The production schema for member saved products has not yet been verified. No unverified table is queried or modified.</p></div>
      <div className="member-card"><p className="eyebrow">ORDER HISTORY</p><h3>Order history temporarily unavailable</h3>
        <p className="member-note">Marketplace order and payment relations remain behind the separate commerce release gate. This page does not read order/payment records or refresh payment status.</p></div>
      <div className="member-card"><p className="eyebrow">ACCOUNT UPDATES</p><h3>Notifications temporarily unavailable</h3>
        <p className="member-note">No notification table or RPC is called until its hosted schema, policies and grants are verified.</p></div>
    </div>
  </section>;
}
