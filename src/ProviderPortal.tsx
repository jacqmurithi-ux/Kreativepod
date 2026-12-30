import { useCallback, useEffect, useState } from 'react';
import { supabase } from './lib/supabase';

type StaffMembership = { id: string; provider_id: string; user_id: string; role: string; status: string };
type Provider = { id: string; provider_name: string; provider_type: string; status: string };
type ProductionJob = { id: string; order_item_id: string; creator_id: string; provider_id: string; provider_service_id: string; quantity: number; status: string; specification_snapshot: Record<string, unknown>; created_at: string };
type ProductionQuote = { id: string; production_job_id: string; quote_version: number; production_cost_minor: number; provider_margin_minor: number; total_quote_minor: number; status: string; valid_until: string };
type Handoff = { id:string; production_job_id:string|null; order_id:string; handoff_type:string; status:string; to_provider_id:string|null; from_provider_id:string|null; proof_reference:string|null; created_at:string };

export default function ProviderPortal() {
  const [loading, setLoading] = useState(true);
  const [staff, setStaff] = useState<StaffMembership[]>([]);
  const [providers, setProviders] = useState<Provider[]>([]);
  const [jobs, setJobs] = useState<ProductionJob[]>([]);
  const [quotes, setQuotes] = useState<ProductionQuote[]>([]);
  const [handoffs,setHandoffs]=useState<Handoff[]>([]);
  const [proofs,setProofs]=useState<Record<string,string>>({});
  const [costs, setCosts] = useState<Record<string,string>>({});
  const [margins, setMargins] = useState<Record<string,string>>({});
  const [validUntil, setValidUntil] = useState<Record<string,string>>({});
  const [busy, setBusy] = useState('');
  const [message, setMessage] = useState('');

  const load = useCallback(async () => {
    if (!supabase) { setLoading(false); setMessage('Provider services are not configured.'); return; }
    setLoading(true);
    const { data: auth } = await supabase.auth.getUser();
    if (!auth.user) { setStaff([]); setLoading(false); return; }
    const { data: memberships, error: staffError } = await supabase.from('kp_provider_staff_memberships')
      .select('id,provider_id,user_id,role,status').eq('user_id',auth.user.id).order('created_at',{ascending:false});
    const rows=(memberships??[]) as StaffMembership[];
    setStaff(rows);
    if (staffError || rows.length===0) { setProviders([]); setJobs([]); setQuotes([]); setLoading(false); if(staffError)setMessage(staffError.message); return; }
    const providerIds=[...new Set(rows.map(row=>row.provider_id))];
    const [providerResult,jobResult,incomingResult,outgoingResult]=await Promise.all([
      supabase.from('kp_fulfilment_providers').select('id,provider_name,provider_type,status').in('id',providerIds),
      supabase.from('kp_production_jobs').select('id,order_item_id,creator_id,provider_id,provider_service_id,quantity,status,specification_snapshot,created_at').in('provider_id',providerIds).order('created_at',{ascending:false}).limit(100),
      supabase.from('kp_fulfilment_handoffs').select('id,production_job_id,order_id,handoff_type,status,to_provider_id,from_provider_id,proof_reference,created_at').in('to_provider_id',providerIds).order('created_at',{ascending:false}).limit(100),
      supabase.from('kp_fulfilment_handoffs').select('id,production_job_id,order_id,handoff_type,status,to_provider_id,from_provider_id,proof_reference,created_at').in('from_provider_id',providerIds).order('created_at',{ascending:false}).limit(100),
    ]);
    setProviders((providerResult.data??[]) as Provider[]);
    const handoffRows=[...(incomingResult.data??[]),...(outgoingResult.data??[])] as Handoff[];
    setHandoffs(Array.from(new Map(handoffRows.map(row=>[row.id,row])).values()));
    const jobRows=(jobResult.data??[]) as ProductionJob[];
    setJobs(jobRows);
    if(jobRows.length){
      const {data:quoteRows,error:quoteError}=await supabase.from('kp_production_quotes')
        .select('id,production_job_id,quote_version,production_cost_minor,provider_margin_minor,total_quote_minor,status,valid_until')
        .in('production_job_id',jobRows.map(job=>job.id)).order('quote_version',{ascending:false});
      setQuotes((quoteRows??[]) as ProductionQuote[]);
      if(quoteError)setMessage(quoteError.message);
    }else setQuotes([]);
    if(providerResult.error||jobResult.error||incomingResult.error||outgoingResult.error)setMessage(providerResult.error?.message??jobResult.error?.message??incomingResult.error?.message??outgoingResult.error?.message??'Provider jobs could not be loaded.');
    setLoading(false);
  },[]);

  useEffect(()=>{void load();},[load]);

  async function acceptInvite(row:StaffMembership){
    if(!supabase||busy)return;
    setBusy(row.provider_id);setMessage('');
    const {error}=await supabase.rpc('kp_provider_staff_accept_invite',{p_provider_id:row.provider_id});
    setBusy('');
    setMessage(error?error.message:'Provider invitation accepted.');
    if(!error)await load();
  }

  async function confirmHandoff(row:Handoff){
    if(!supabase||busy)return;
    const proof=(proofs[row.id]??'').trim();
    if(!proof){setMessage('Enter the provider receipt or custody proof reference.');return;}
    setBusy(row.id);setMessage('');
    const {error}=await supabase.rpc('kp_confirm_fulfilment_handoff',{
      p_handoff_id:row.id,p_proof_reference:proof,p_request_id:crypto.randomUUID(),
    });
    setBusy('');setMessage(error?error.message:'Provider custody receipt confirmed.');
    if(!error)await load();
  }

  async function updateJobStatus(job:ProductionJob,status:string){
    if(!supabase||busy)return;
    setBusy(job.id);setMessage('');
    const {error}=await supabase.rpc('kp_provider_update_production_job_status',{
      p_job_id:job.id,p_status:status,p_request_id:crypto.randomUUID(),
    });
    setBusy('');setMessage(error?error.message:`Production job moved to ${status.replaceAll('_',' ')}.`);
    if(!error)await load();
  }

  async function createReturnHandoff(job:ProductionJob){
    if(!supabase||busy)return;
    setBusy(job.id);setMessage('');
    const {error}=await supabase.rpc('kp_provider_create_return_handoff',{
      p_job_id:job.id,p_request_id:crypto.randomUUID(),
    });
    setBusy('');setMessage(error?error.message:'Return custody handoff sent to creator for confirmation.');
    if(!error)await load();
  }

  async function submitQuote(job:ProductionJob){
    if(!supabase||busy)return;
    const productionCost=Math.round(Number(costs[job.id])*100);
    const margin=Math.round(Number(margins[job.id])*100);
    const until=validUntil[job.id]||new Date(Date.now()+7*24*60*60*1000).toISOString();
    if(!Number.isSafeInteger(productionCost)||productionCost<0||!Number.isSafeInteger(margin)||margin<0){
      setMessage('Enter valid non-negative production cost and provider margin in KES.');return;
    }
    setBusy(job.id);setMessage('');
    const {error}=await supabase.rpc('kp_provider_submit_production_quote',{
      p_job_id:job.id,p_production_cost_minor:productionCost,p_provider_margin_minor:margin,
      p_line_items:[{description:'Production and branding',quantity:job.quantity}],
      p_valid_until:new Date(until).toISOString(),p_request_id:crypto.randomUUID(),
    });
    setBusy('');
    setMessage(error?error.message:'Versioned production quote submitted to the creator for approval.');
    if(!error)await load();
  }

  if(loading)return <section className="portal-section"><p className="eyebrow">PROVIDER WORKSPACE</p><h2>Loading provider operations…</h2></section>;
  const active=staff.filter(row=>row.status==='active');
  const invited=staff.filter(row=>row.status==='invited');
  const canQuote=active.some(row=>['provider_manager','production_operator'].includes(row.role));

  return <section className="portal-section" id="provider-workspace">
    <div className="portal-heading"><div><p className="eyebrow">KREATIVE POD / PROVIDER AREA</p><h2>Provider operations.</h2><p className="portal-intro">Review assigned production jobs and submit versioned quotes for creator approval.</p></div></div>
    {message&&<p className="portal-message" role="status">{message}</p>}
    {invited.map(row=><article className="review-card" key={row.id}>
      <h3>Provider invitation</h3><p>{providers.find(provider=>provider.id===row.provider_id)?.provider_name??'KREATIVE POD provider'} · {row.role.replaceAll('_',' ')}</p>
      <button className="portal-primary" type="button" disabled={busy===row.provider_id} onClick={()=>void acceptInvite(row)}>{busy===row.provider_id?'Accepting…':'Accept invitation'}</button>
    </article>)}
    {staff.length===0&&<div className="application-state"><h3>No provider access is assigned to this account.</h3><p>Ask the KREATIVE POD platform administrator to invite your account to a provider team.</p></div>}
    {active.map(row=><div className="portal-notice" key={row.id}>
      <strong>{providers.find(provider=>provider.id===row.provider_id)?.provider_name??'Provider'}</strong>
      <span> · {row.role.replaceAll('_',' ')} · {providers.find(provider=>provider.id===row.provider_id)?.status??'unknown'}</span>
    </div>)}
    <div className="admin-panel">
      <div className="portal-subheading"><div><p className="eyebrow">CUSTODY HANDOFFS</p><h3>Incoming provider receipts</h3></div></div>
      {handoffs.filter(row=>row.to_provider_id&&row.status==='pending').length===0?<p className="portal-empty">No incoming custody handoffs require confirmation.</p>:handoffs.filter(row=>row.to_provider_id&&row.status==='pending').map(row=><article className="review-card" key={row.id}>
        <strong>{row.handoff_type.replaceAll('_',' ')} · order {row.order_id}</strong><small>Job {row.production_job_id?.slice(0,8)??'—'}</small>
        <label>Receipt / proof reference<input value={proofs[row.id]??''} onChange={event=>setProofs(rows=>({...rows,[row.id]:event.target.value}))} required /></label>
        <button className="portal-primary" type="button" disabled={busy===row.id} onClick={()=>void confirmHandoff(row)}>Confirm custody received</button>
      </article>)}
    </div>
    <div className="admin-panel">
      <div className="portal-subheading"><div><p className="eyebrow">PRODUCTION QUEUE</p><h3>Assigned jobs</h3></div><span className="portal-count">{jobs.length} jobs</span></div>
      {jobs.length===0?<p className="portal-empty">No production jobs have been assigned to this provider yet.</p>:jobs.map(job=>{
        const jobQuotes=quotes.filter(quote=>quote.production_job_id===job.id);
        return <article className="review-card" key={job.id}>
          <div className="review-card-head"><div><h4>Production job · {job.id.slice(0,8)}</h4><span className="portal-meta">Quantity {job.quantity} · {new Date(job.created_at).toLocaleDateString()}</span></div><span className="review-status">{job.status.replaceAll('_',' ').toUpperCase()}</span></div>
          <p className="portal-meta">Order item: {job.order_item_id} · Creator: {job.creator_id}</p>
          {jobQuotes.map(quote=><p className="portal-meta" key={quote.id}>Quote v{quote.quote_version}: KES {(quote.total_quote_minor/100).toFixed(2)} · {quote.status} · valid until {new Date(quote.valid_until).toLocaleDateString()}</p>)}
          {job.status==='in_production'&&<button className="portal-primary" type="button" disabled={busy===job.id} onClick={()=>void updateJobStatus(job,'quality_check')}>Move to quality check</button>}
          {job.status==='quality_check'&&<button className="portal-primary" type="button" disabled={busy===job.id} onClick={()=>void updateJobStatus(job,'completed')}>Mark production completed</button>}
          {job.status==='completed'&&!handoffs.some(row=>row.production_job_id===job.id&&row.handoff_type==='custody_out'&&['pending','confirmed'].includes(row.status))&&<button className="portal-primary" type="button" disabled={busy===job.id} onClick={()=>void createReturnHandoff(job)}>Create return handoff to creator</button>}
          {canQuote&&['requested','quoted','awaiting_creator_approval'].includes(job.status)&&<form className="portal-form" onSubmit={event=>{event.preventDefault();void submitQuote(job);}}>
            <h4>Submit production quote</h4><div className="portal-inline-fields">
              <label>Production cost (KES)<input type="number" min="0" step="0.01" value={costs[job.id]??''} onChange={event=>setCosts(rows=>({...rows,[job.id]:event.target.value}))} required /></label>
              <label>Provider margin (KES)<input type="number" min="0" step="0.01" value={margins[job.id]??''} onChange={event=>setMargins(rows=>({...rows,[job.id]:event.target.value}))} required /></label>
            </div><label>Quote valid until<input type="datetime-local" value={validUntil[job.id]??''} onChange={event=>setValidUntil(rows=>({...rows,[job.id]:event.target.value}))} /></label>
            <button className="portal-primary" type="submit" disabled={busy===job.id}>{busy===job.id?'Submitting…':'Submit quote for creator approval'}</button>
          </form>}
        </article>;
      })}
    </div>
    <p className="portal-footnote">Provider staff cannot approve their own quotes, change order totals, access other providers' jobs, or initiate customer payments. The creator must approve the quote before production cost is accepted.</p>
  </section>;
}
