import { useCallback, useEffect, useState } from 'react';
import { supabase } from './lib/supabase';

type ProductOption = { id: string; name: string; product_type: 'physical' | 'digital'; status: string };
type ProviderService = { id: string; provider_id: string; service_code: string; name: string };
type PaidOrderItem = { id: string; order_id: string; product_id: string; product_name_snapshot: string; quantity: number; merchandise_total_minor: number; product_type_snapshot: string; kp_orders: Array<{ order_number: string; status: string; payment_status: string }> };
type Job = { id: string; order_item_id: string; quantity: number; status: string; created_at: string };
type Quote = { id: string; production_job_id: string; quote_version: number; production_cost_minor: number; provider_margin_minor: number; total_quote_minor: number; status: string; valid_until: string };

export default function CreatorProductionPanel({ products }: { products: ProductOption[] }) {
  const [services,setServices]=useState<ProviderService[]>([]);
  const [items,setItems]=useState<PaidOrderItem[]>([]);
  const [jobs,setJobs]=useState<Job[]>([]);
  const [quotes,setQuotes]=useState<Quote[]>([]);
  const [productId,setProductId]=useState('');
  const [serviceId,setServiceId]=useState('');
  const [orderItemId,setOrderItemId]=useState('');
  const [quantity,setQuantity]=useState('1');
  const [busy,setBusy]=useState(false);
  const [message,setMessage]=useState('');

  const load=useCallback(async()=>{
    if(!supabase)return;
    const {data:auth}=await supabase.auth.getUser();
    if(!auth.user)return;
    const [serviceResult,itemResult,jobResult]=await Promise.all([
      supabase.from('kp_provider_services').select('id,provider_id,service_code,name').eq('status','active').eq('service_type','print_on_demand').order('name'),
      supabase.from('kp_order_items').select('id,order_id,product_id,product_name_snapshot,quantity,merchandise_total_minor,product_type_snapshot,kp_orders!inner(order_number,status,payment_status)').eq('creator_id',auth.user.id).eq('product_type_snapshot','physical').order('created_at',{ascending:false}).limit(100),
      supabase.from('kp_production_jobs').select('id,order_item_id,quantity,status,created_at').eq('creator_id',auth.user.id).order('created_at',{ascending:false}).limit(50),
    ]);
    setServices((serviceResult.data??[]) as ProviderService[]);
    setItems(((itemResult.data??[]) as PaidOrderItem[]).filter(item=>item.kp_orders?.[0]?.status==='paid'&&item.kp_orders?.[0]?.payment_status==='paid'));
    const jobRows=(jobResult.data??[]) as Job[];
    setJobs(jobRows);
    if(jobRows.length){
      const {data:quoteRows,error}=await supabase.from('kp_production_quotes')
        .select('id,production_job_id,quote_version,production_cost_minor,provider_margin_minor,total_quote_minor,status,valid_until')
        .in('production_job_id',jobRows.map(job=>job.id)).order('quote_version',{ascending:false});
      setQuotes((quoteRows??[]) as Quote[]);
      if(error)setMessage(error.message);
    }else setQuotes([]);
    if(serviceResult.error||itemResult.error||jobResult.error)
      setMessage(serviceResult.error?.message??itemResult.error?.message??jobResult.error?.message??'Production options could not be loaded.');
    if(!productId){const first=products.find(product=>product.product_type==='physical');if(first)setProductId(first.id);}
    if(!serviceId&&serviceResult.data?.length)setServiceId(serviceResult.data[0].id);
    if(!orderItemId&&itemResult.data?.length){
      const paid=(itemResult.data as unknown as PaidOrderItem[]).find(item=>item.kp_orders?.[0]?.status==='paid'&&item.kp_orders?.[0]?.payment_status==='paid');
      if(paid)setOrderItemId(paid.id);
    }
  },[orderItemId,productId,products,serviceId]);

  useEffect(()=>{void load();},[load]);

  async function run(label:string,action:()=>Promise<{error:{message:string}|null}>){
    if(!supabase||busy)return;
    setBusy(true);setMessage('');
    const {error}=await action();
    setBusy(false);setMessage(error?error.message:label);
    if(!error)await load();
  }

  async function saveProviderOption(){
    await run('Made-to-order provider service assigned to product.',async()=>{
      const {error}=await supabase!.rpc('kp_creator_set_product_fulfilment_option',{
        p_product_id:productId,p_provider_service_id:serviceId,p_location_id:null,p_request_id:crypto.randomUUID(),
      });return {error};
    });
  }

  async function requestJob(){
    const qty=Number(quantity);
    if(!Number.isInteger(qty)||qty<1){setMessage('Enter a valid production quantity.');return;}
    await run('Production job requested from the selected provider.',async()=>{
      const {error}=await supabase!.rpc('kp_creator_request_production_job',{
        p_order_item_id:orderItemId,p_quantity:qty,p_specification_snapshot:{},p_request_id:crypto.randomUUID(),
      });return {error};
    });
  }

  async function decideQuote(quote:Quote,accept:boolean){
    await run(accept?'Production quote accepted. Approved POD cost is now recorded.':'Production quote rejected.',async()=>{
      const {error}=await supabase!.rpc('kp_creator_decide_production_quote',{
        p_quote_id:quote.id,p_accept:accept,p_request_id:crypto.randomUUID(),
      });return {error};
    });
  }

  return <div className="product-subsection">
    <div className="portal-subheading"><div><p className="eyebrow">PRINT-ON-DEMAND</p><h4>Provider production</h4></div><span className="portal-count">{jobs.length} jobs</span></div>
    <p className="portal-footnote">Choose an active production partner for a physical product. After a paid order, request production for its item. The provider submits a quote and you must approve it before the production cost is accepted.</p>
    <div className="portal-form">
      <label>Physical product<select value={productId} onChange={event=>setProductId(event.target.value)}>{products.filter(product=>product.product_type==='physical').map(product=><option key={product.id} value={product.id}>{product.name}</option>)}</select></label>
      <label>Active provider service<select value={serviceId} onChange={event=>setServiceId(event.target.value)}>{services.map(service=><option key={service.id} value={service.id}>{service.name} · {service.service_code}</option>)}</select></label>
      <button className="portal-primary" type="button" disabled={busy||!productId||!serviceId} onClick={()=>void saveProviderOption()}>Assign production service</button>
    </div>
    <div className="portal-form">
      <h4>Request production for a paid order</h4>
      <label>Paid physical order item<select value={orderItemId} onChange={event=>setOrderItemId(event.target.value)}>{items.map(item=><option key={item.id} value={item.id}>{item.kp_orders[0]?.order_number ?? item.order_id} · {item.product_name_snapshot} · {item.quantity} ordered</option>)}</select></label>
      <label>Quantity to produce<input type="number" min="1" max="100" step="1" value={quantity} onChange={event=>setQuantity(event.target.value)} /></label>
      <button className="portal-primary" type="button" disabled={busy||!orderItemId} onClick={()=>void requestJob()}>Request provider quote</button>
      {items.length===0&&<p className="portal-empty">Paid physical order items will appear here.</p>}
    </div>
    {jobs.map(job=><article className="review-card" key={job.id}>
      <div className="review-card-head"><div><h4>Production job · {job.id.slice(0,8)}</h4><span className="portal-meta">Quantity {job.quantity} · {new Date(job.created_at).toLocaleDateString()}</span></div><span className="review-status">{job.status.replaceAll('_',' ').toUpperCase()}</span></div>
      {quotes.filter(quote=>quote.production_job_id===job.id).map(quote=><div className="variant-row" key={quote.id}>
        <div><strong>Quote v{quote.quote_version} · KES {(quote.total_quote_minor/100).toFixed(2)}</strong><small>Production KES {(quote.production_cost_minor/100).toFixed(2)} + provider margin KES {(quote.provider_margin_minor/100).toFixed(2)} · {quote.status} · valid until {new Date(quote.valid_until).toLocaleString()}</small></div>
        {quote.status==='submitted'&&<div className="review-actions"><button className="portal-primary" type="button" disabled={busy} onClick={()=>void decideQuote(quote,true)}>Accept quote</button><button className="portal-danger" type="button" disabled={busy} onClick={()=>void decideQuote(quote,false)}>Reject quote</button></div>}
      </div>)}
    </article>)}
    {message&&<p className="portal-message" role="status">{message}</p>}
  </div>;
}
