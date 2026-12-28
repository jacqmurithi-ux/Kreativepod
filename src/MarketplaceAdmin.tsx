import { useCallback,useEffect,useState } from 'react';
import { supabase } from './lib/supabase';

type Application={id:string;display_name:string;business_name:string|null;category:string;bio:string;public_link:string|null;location_label:string|null;status:string;created_at:string};
type Product={id:string;title:string;slug:string;price_kes:number;status:string;creator_id:string};
export default function MarketplaceAdmin(){
 const [loading,setLoading]=useState(true),[allowed,setAllowed]=useState(false),[busy,setBusy]=useState(false),[message,setMessage]=useState('');
 const [apps,setApps]=useState<Application[]>([]),[products,setProducts]=useState<Product[]>([]),[slugs,setSlugs]=useState<Record<string,string>>({}),[notes,setNotes]=useState<Record<string,string>>({});
 const load=useCallback(async()=>{
  if(!supabase){setLoading(false);return;}setLoading(true);
  const {data:auth}=await supabase.auth.getUser();if(!auth.user){setAllowed(false);setLoading(false);return;}
  const {data:access,error:accessError}=await supabase.rpc('kp_marketplace_admin_access');
  if(accessError||access!==true){setAllowed(false);setMessage(accessError?.message??'Marketplace administrator access is required.');setLoading(false);return;}
  setAllowed(true);
  const [{data:a,error:ae},{data:p,error:pe}]=await Promise.all([
   supabase.from('kp_creator_applications').select('id,display_name,business_name,category,bio,public_link,location_label,status,created_at').in('status',['submitted','under_review']).order('created_at',{ascending:true}),
   supabase.from('kp_products').select('id,title,slug,price_kes,status,creator_id').in('status',['pending_review','rejected']).order('created_at',{ascending:true})
  ]);
  if(ae||pe)setMessage(ae?.message??pe?.message??'Review queues could not be loaded.');
  setApps((a??[]) as Application[]);setProducts((p??[]) as Product[]);setLoading(false);
 },[]);
 useEffect(()=>{void load();},[load]);
 async function reviewApplication(id:string,decision:'under_review'|'approved'|'rejected'){
  if(!supabase)return;const slug=(slugs[id]??'').trim().toLowerCase();
  if(decision==='approved'&&!/^[a-z0-9]+(-[a-z0-9]+)*$/.test(slug)){setMessage('Enter a valid creator slug before approval.');return;}
  setBusy(true);const {error}=await supabase.rpc('kp_review_creator_application',{p_application_id:id,p_decision:decision,p_creator_slug:decision==='approved'?slug:null,p_reviewer_note:notes[id]||null});setBusy(false);
  if(error){setMessage(error.message);return;}setMessage('Creator application updated through the guarded review workflow.');await load();
 }
 async function reviewProduct(id:string,decision:'published'|'rejected'){
  if(!supabase)return;setBusy(true);const {error}=await supabase.rpc('kp_review_product',{p_product_id:id,p_decision:decision,p_note:notes[id]||null});setBusy(false);
  if(error){setMessage(error.message);return;}setMessage('Product review decision recorded and audited.');await load();
 }
 if(loading)return <section className="portal-section"><p className="eyebrow">MARKETPLACE ADMIN</p><h2>Loading review queues…</h2></section>;
 if(!allowed)return <section className="portal-section"><p className="eyebrow">MARKETPLACE ADMIN</p><h2>Restricted area</h2><p>{message||'Sign in with an authorized marketplace-admin account.'}</p></section>;
 return <section className="portal-section"><div className="section-heading"><div><p className="eyebrow">MARKETPLACE OPERATIONS</p><h2>Review <em>workspace.</em></h2></div><p>All decisions use the existing guarded database functions. Club roles do not grant marketplace-admin access.</p></div>
 <div className="portal-card"><p className="eyebrow">CREATOR APPLICATIONS</p><h3>{apps.length} awaiting review</h3>{apps.length?apps.map(a=><article className="portal-product-row" key={a.id}><div><strong>{a.business_name||a.display_name}</strong><p>{a.category} · {a.status} · {a.location_label||'Location not supplied'}</p><p>{a.bio}</p>{a.public_link&&<a href={a.public_link} target="_blank" rel="noreferrer">Portfolio ↗</a>}</div><div className="portal-form"><label>Creator URL slug<input value={slugs[a.id]??''} onChange={e=>setSlugs(s=>({...s,[a.id]:e.target.value}))} placeholder="creator-name"/></label><label>Reviewer note<input value={notes[a.id]??''} maxLength={500} onChange={e=>setNotes(s=>({...s,[a.id]:e.target.value}))}/></label><div><button className="portal-quiet-button" disabled={busy} onClick={()=>void reviewApplication(a.id,'under_review')}>Mark in review</button><button className="portal-primary" disabled={busy} onClick={()=>void reviewApplication(a.id,'approved')}>Approve</button><button className="portal-quiet-button" disabled={busy} onClick={()=>void reviewApplication(a.id,'rejected')}>Reject</button></div></div></article>):<p>No creator applications await review.</p>}</div>
 <div className="portal-card"><p className="eyebrow">PRODUCT MODERATION</p><h3>{products.length} products to review</h3>{products.length?products.map(p=><article className="portal-product-row" key={p.id}><div><strong>{p.title}</strong><p>/{p.slug} · KSh {Number(p.price_kes).toLocaleString('en-KE')} · {p.status}</p><small>Creator: {p.creator_id}</small></div><div className="portal-form"><label>Reviewer note<input value={notes[p.id]??''} maxLength={500} onChange={e=>setNotes(s=>({...s,[p.id]:e.target.value}))}/></label><div><button className="portal-primary" disabled={busy} onClick={()=>void reviewProduct(p.id,'published')}>Publish</button><button className="portal-quiet-button" disabled={busy} onClick={()=>void reviewProduct(p.id,'rejected')}>Reject</button></div></div></article>):<p>No products await moderation.</p>}</div>
 {message&&<p className="form-feedback" role="status">{message}</p>}<button className="portal-quiet-button" onClick={()=>void load()}>Refresh review queues</button></section>;
}
