import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';

type Destination = { destination_id:string; provider:string; masked_reference:string; status:string; is_default:boolean; verified_at:string|null; created_at:string };

export default function CreatorPayoutSettings(){
  const [destinations,setDestinations]=useState<Destination[]>([]);
  const [provider,setProvider]=useState('paystack');
  const [reference,setReference]=useState('');
  const [busy,setBusy]=useState(false);
  const [message,setMessage]=useState('');

  const load=useCallback(async()=>{
    if(!supabase)return;
    const {data,error}=await supabase.rpc('kp_creator_list_payout_destinations');
    if(error){setMessage(error.message);return;}
    setDestinations((data??[]) as Destination[]);
  },[]);

  useEffect(()=>{void load();},[load]);

  async function submit(event:FormEvent<HTMLFormElement>){
    event.preventDefault();
    if(!supabase||busy)return;
    setBusy(true);setMessage('');
    const {error}=await supabase.rpc('kp_creator_submit_payout_destination',{
      p_provider:provider,p_protected_reference:reference.trim(),p_request_id:crypto.randomUUID(),
    });
    setBusy(false);
    setMessage(error?error.message:'Payout destination submitted for ownership verification.');
    if(!error){setReference('');await load();}
  }

  return <div className="product-subsection">
    <div className="portal-subheading"><div><p className="eyebrow">CREATOR FINANCE</p><h4>Payout destination</h4></div><span className="portal-count">{destinations.length} saved</span></div>
    <form className="portal-form" onSubmit={submit}>
      <label>Destination provider<select value={provider} onChange={event=>setProvider(event.target.value)}><option value="paystack">Paystack</option><option value="mobile_money">Mobile money</option><option value="bank_transfer">Bank transfer</option></select></label>
      <label>Protected provider reference<input value={reference} onChange={event=>setReference(event.target.value)} minLength={8} maxLength={240} required placeholder="Enter a provider token or protected reference" /></label>
      <button className="portal-primary" type="submit" disabled={busy}>{busy?'Submitting…':'Submit payout destination'}</button>
    </form>
    {destinations.map(row=><div className="variant-row" key={row.destination_id}>
      <div><strong>{row.provider.replaceAll('_',' ')} · {row.masked_reference}</strong><small>{row.status.replaceAll('_',' ')}{row.is_default?' · default':''}{row.verified_at?' · verified '+new Date(row.verified_at).toLocaleDateString():''}</small></div>
    </div>)}
    {destinations.length===0&&<p className="portal-empty">No payout destination has been submitted.</p>}
    <p className="portal-footnote">Only a masked reference is shown here. A platform administrator must verify ownership before the destination can be used in payout preparation. No payout transfer is initiated from this page.</p>
    {message&&<p className="portal-message" role="status">{message}</p>}
  </div>;
}
