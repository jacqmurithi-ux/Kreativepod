import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { supabase } from './lib/supabase';

type Provider = { id: string; provider_name: string; provider_type: string; status: string };
type Service = { id: string; provider_id: string; service_code: string; name: string; service_type: string; status: string };
type Staff = { id: string; provider_id: string; user_id: string; role: string; status: string };
type FeePolicy = { id: string; policy_key: string; version: number; fee_basis_points: number; status: string; effective_from: string; effective_to: string | null };
type Refund = { id: string; order_id: string; amount_minor: number; currency: string; reason_code: string; status: string };
type Dispute = { id: string; order_id: string; case_type: string; status: string; description: string };
type PayoutBatch = { id: string; schedule_date: string; status: string; created_by: string | null; approved_by: string | null };
type FinanceHold = { id: string; order_id: string; hold_code: string; status: string; created_at: string };
type Earning = { id: string; creator_id: string; creator_entitlement_minor: number; currency: string; status: string; eligible_at: string };
type LedgerTransaction = { id: string; transaction_type: string; source_type: string; currency: string; effective_at: string; status: string };
type PayoutItem = { id: string; batch_id: string; creator_id: string; eligible_payout_minor: number; status: string };
type DestinationReview = { destination_id:string; creator_id:string; provider:string; masked_reference:string; status:string; created_at:string };

function requestId() { return crypto.randomUUID(); }

export default function AdminCommerceOperations() {
  const [providers, setProviders] = useState<Provider[]>([]);
  const [services, setServices] = useState<Service[]>([]);
  const [staff, setStaff] = useState<Staff[]>([]);
  const [feePolicies, setFeePolicies] = useState<FeePolicy[]>([]);
  const [refunds, setRefunds] = useState<Refund[]>([]);
  const [disputes, setDisputes] = useState<Dispute[]>([]);
  const [payoutBatches, setPayoutBatches] = useState<PayoutBatch[]>([]);
  const [financeHolds,setFinanceHolds]=useState<FinanceHold[]>([]);
  const [earnings,setEarnings]=useState<Earning[]>([]);
  const [ledgerTransactions,setLedgerTransactions]=useState<LedgerTransaction[]>([]);
  const [payoutItems,setPayoutItems]=useState<PayoutItem[]>([]);
  const [destinationReviews,setDestinationReviews]=useState<DestinationReview[]>([]);
  const [providerName, setProviderName] = useState('');
  const [providerId, setProviderId] = useState('');
  const [serviceCode, setServiceCode] = useState('apparel_printing');
  const [serviceName, setServiceName] = useState('Apparel printing');
  const [staffUserId, setStaffUserId] = useState('');
  const [staffRole, setStaffRole] = useState('production_operator');
  const [locationLabel, setLocationLabel] = useState('');
  const [locationAddress, setLocationAddress] = useState('');
  const [feeVersion, setFeeVersion] = useState('1');
  const [feeBasisPoints, setFeeBasisPoints] = useState('');
  const [feeEffectiveFrom, setFeeEffectiveFrom] = useState(new Date().toISOString().slice(0, 10));
  const [payoutDate, setPayoutDate] = useState('');
  const [resolutionCodes, setResolutionCodes] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');

  const load = useCallback(async () => {
    if (!supabase) return;
    const [providerResult, serviceResult, staffResult, policyResult, refundResult, disputeResult, payoutResult, holdResult, earningResult, ledgerResult, payoutItemResult, destinationResult] = await Promise.all([
      supabase.from('kp_fulfilment_providers').select('id,provider_name,provider_type,status').order('provider_name'),
      supabase.from('kp_provider_services').select('id,provider_id,service_code,name,service_type,status').order('created_at', { ascending: false }),
      supabase.from('kp_provider_staff_memberships').select('id,provider_id,user_id,role,status').order('created_at', { ascending: false }),
      supabase.from('kp_platform_fee_policies').select('id,policy_key,version,fee_basis_points,status,effective_from,effective_to').order('effective_from', { ascending: false }),
      supabase.from('kp_refunds').select('id,order_id,amount_minor,currency,reason_code,status').order('created_at', { ascending: false }).limit(30),
      supabase.from('kp_disputes').select('id,order_id,case_type,status,description').order('created_at', { ascending: false }).limit(30),
      supabase.from('kp_payout_batches').select('id,schedule_date,status,created_by,approved_by').order('schedule_date', { ascending: false }).limit(20),
      supabase.from('kp_finance_reconciliation_holds').select('id,order_id,hold_code,status,created_at').eq('status','open').order('created_at',{ascending:false}).limit(50),
      supabase.from('kp_creator_earning_entries').select('id,creator_id,creator_entitlement_minor,currency,status,eligible_at').order('created_at',{ascending:false}).limit(50),
      supabase.from('kp_ledger_transactions').select('id,transaction_type,source_type,currency,effective_at,status').order('effective_at',{ascending:false}).limit(30),
      supabase.from('kp_payout_items').select('id,batch_id,creator_id,eligible_payout_minor,status').order('created_at',{ascending:false}).limit(50),
      supabase.rpc('kp_admin_list_pending_payout_destinations'),
    ]);
    const failures = [providerResult, serviceResult, staffResult, policyResult, refundResult, disputeResult, payoutResult, holdResult, earningResult, ledgerResult, payoutItemResult, destinationResult]
      .filter(result => result.error);
    if (failures.length) setMessage(failures[0].error?.message ?? 'Some commerce operations could not be loaded.');
    setProviders((providerResult.data ?? []) as Provider[]);
    setServices((serviceResult.data ?? []) as Service[]);
    setStaff((staffResult.data ?? []) as Staff[]);
    setFeePolicies((policyResult.data ?? []) as FeePolicy[]);
    setRefunds((refundResult.data ?? []) as Refund[]);
    setDisputes((disputeResult.data ?? []) as Dispute[]);
    setPayoutBatches((payoutResult.data ?? []) as PayoutBatch[]);
    setFinanceHolds((holdResult.data??[]) as FinanceHold[]);
    setEarnings((earningResult.data??[]) as Earning[]);
    setLedgerTransactions((ledgerResult.data??[]) as LedgerTransaction[]);
    setPayoutItems((payoutItemResult.data??[]) as PayoutItem[]);
    setDestinationReviews((destinationResult.data??[]) as DestinationReview[]);
    if (!providerId && providerResult.data?.length) setProviderId(providerResult.data[0].id);
  }, [providerId]);

  useEffect(() => { void load(); }, [load]);

  async function perform(label: string, action: () => Promise<{ error: { message: string } | null }>) {
    if (!supabase || busy) return;
    setBusy(true); setMessage('');
    try {
      const result = await action();
      setMessage(result.error ? result.error.message : label);
      if (!result.error) await load();
    } catch (error) {
      setMessage(error instanceof Error ? error.message : 'The operation could not be completed.');
    } finally { setBusy(false); }
  }

  async function createProvider(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    await perform('Provider registered in pending review.', async () => {
      const { error } = await supabase!.rpc('kp_admin_create_provider', {
        p_provider_name: providerName.trim(), p_provider_type: 'production',
        p_contact_snapshot: {}, p_request_id: requestId(),
      });
      return { error };
    });
    setProviderName('');
  }

  async function setProviderStatus(provider: Provider, status: string) {
    await perform(`Provider ${status}.`, async () => {
      const { error } = await supabase!.rpc('kp_admin_set_provider_status', {
        p_provider_id: provider.id, p_status: status, p_request_id: requestId(),
      });
      return { error };
    });
  }

  async function createService(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    await perform('Provider service created in pending review.', async () => {
      const { error } = await supabase!.rpc('kp_admin_create_provider_service', {
        p_provider_id: providerId, p_service_code: serviceCode.trim().toLowerCase(),
        p_name: serviceName.trim(), p_service_type: 'print_on_demand',
        p_description: serviceName.trim(), p_request_id: requestId(),
      });
      return { error };
    });
  }

  async function setServiceStatus(service: Service, status: string) {
    await perform(`Provider service ${status}.`, async () => {
      const { error } = await supabase!.rpc('kp_admin_set_provider_service_status', {
        p_service_id: service.id, p_status: status, p_request_id: requestId(),
      });
      return { error };
    });
  }

  async function setStaffStatus(row:Staff,status:string){
    await perform(`Provider staff access ${status}.`,async()=>{
      const {error}=await supabase!.rpc('kp_admin_set_provider_staff',{
        p_provider_id:row.provider_id,p_user_id:row.user_id,p_role:row.role,
        p_status:status,p_request_id:requestId(),
      });return {error};
    });
  }

  async function inviteStaff(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    await perform('Provider staff invitation recorded. The invited user must sign in and accept.', async () => {
      const { error } = await supabase!.rpc('kp_admin_set_provider_staff', {
        p_provider_id: providerId, p_user_id: staffUserId.trim(), p_role: staffRole,
        p_status: 'invited', p_request_id: requestId(),
      });
      return { error };
    });
    setStaffUserId('');
  }

  async function createLocation(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    await perform('Provider location added.', async () => {
      const { error } = await supabase!.rpc('kp_admin_create_provider_location', {
        p_provider_id: providerId, p_label: locationLabel.trim(),
        p_address_snapshot: { address_text: locationAddress.trim(), country_code: 'KE' },
        p_location_type: 'pickup_point', p_request_id: requestId(),
      });
      return { error };
    });
    setLocationLabel(''); setLocationAddress('');
  }

  async function createFeePolicy(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const version = Number(feeVersion), basisPoints = Number(feeBasisPoints);
    if (!Number.isInteger(version) || version < 1 || !Number.isInteger(basisPoints) || basisPoints < 0 || basisPoints > 10000) {
      setMessage('Enter a positive policy version and a fee rate from 0 to 10,000 basis points.');
      return;
    }
    await perform('Fee policy draft created. A different administrator must approve it.', async () => {
      const { error } = await supabase!.rpc('kp_admin_create_fee_policy', {
        p_policy_key: 'marketplace_sales_fee', p_version: version,
        p_fee_basis_points: basisPoints, p_effective_from: new Date(feeEffectiveFrom).toISOString(),
      });
      return { error };
    });
  }

  async function approveFeePolicy(policy: FeePolicy) {
    await perform('Fee policy approved.', async () => {
      const { error } = await supabase!.rpc('kp_admin_approve_fee_policy', {
        p_policy_id: policy.id, p_request_id: requestId(),
      });
      return { error };
    });
  }

  async function retireFeePolicy(policy: FeePolicy) {
    const effectiveTo = window.prompt('Retirement effective date (YYYY-MM-DD)');
    if (!effectiveTo) return;
    await perform('Fee policy retired at the selected effective date.', async () => {
      const { error } = await supabase!.rpc('kp_admin_retire_fee_policy', {
        p_policy_id: policy.id, p_effective_to: new Date(effectiveTo).toISOString(),
        p_request_id: requestId(),
      });
      return { error };
    });
  }

  async function verifyDestination(row:DestinationReview,approve:boolean,makeDefault:boolean){
    await perform(approve?'Payout destination ownership verified.':'Payout destination rejected.',async()=>{
      const {error}=await supabase!.rpc('kp_admin_verify_payout_destination',{
        p_destination_id:row.destination_id,p_approve:approve,p_make_default:makeDefault,p_request_id:requestId(),
      });return {error};
    });
  }

  async function preparePayoutBatch(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    await perform('Payout batch prepared. No transfer has been initiated.', async () => {
      const { error } = await supabase!.rpc('kp_admin_prepare_payout_batch', {
        p_schedule_date: payoutDate, p_idempotency_key: requestId(),
      });
      return { error };
    });
  }

  async function approvePayoutBatch(batch: PayoutBatch) {
    await perform('Payout batch approved. Transfers remain external and disabled here.', async () => {
      const { error } = await supabase!.rpc('kp_admin_approve_payout_batch', {
        p_batch_id: batch.id, p_request_id: requestId(),
      });
      return { error };
    });
  }

  async function decideRefund(refund: Refund, approve: boolean) {
    await perform(approve ? 'Refund approved for external processing.' : 'Refund request cancelled.', async () => {
      const { error } = await supabase!.rpc('kp_admin_decide_refund', {
        p_refund_id: refund.id, p_approve: approve, p_request_id: requestId(),
      });
      return { error };
    });
  }

  async function resolveDispute(dispute: Dispute, status: 'resolved' | 'rejected' | 'closed') {
    const code = (resolutionCodes[dispute.id] ?? '').trim();
    if (!code) { setMessage('Enter a resolution code before closing a dispute.'); return; }
    await perform('Dispute resolution recorded.', async () => {
      const { error } = await supabase!.rpc('kp_admin_resolve_dispute', {
        p_dispute_id: dispute.id, p_status: status, p_resolution_code: code,
        p_request_id: requestId(),
      });
      return { error };
    });
  }

  return <section className="admin-commerce-operations">
    <div className="admin-panel">
      <div className="portal-subheading"><div><p className="eyebrow">PROVIDER OPERATIONS</p><h3>Production partners and staff</h3></div><span className="portal-count">{providers.length} providers</span></div>
      <form className="portal-form" onSubmit={createProvider}>
        <label>Register production provider<input value={providerName} onChange={event => setProviderName(event.target.value)} required maxLength={160} placeholder="Provider name" /></label>
        <button className="portal-primary" type="submit" disabled={busy}>Register provider</button>
      </form>
      {providers.map(provider => <article className="review-card" key={provider.id}>
        <div className="review-card-head"><div><h4>{provider.provider_name}</h4><span className="portal-meta">{provider.provider_type}</span></div><span className={provider.status === 'active' ? 'review-status active' : 'review-status'}>{provider.status.toUpperCase()}</span></div>
        {provider.status === 'pending' && <button className="portal-primary" type="button" disabled={busy} onClick={() => void setProviderStatus(provider,'active')}>Approve provider</button>}
        {provider.status === 'active' && <button className="portal-danger" type="button" disabled={busy} onClick={() => void setProviderStatus(provider,'suspended')}>Suspend provider</button>}
        {provider.status === 'suspended' && <button className="portal-primary" type="button" disabled={busy} onClick={() => void setProviderStatus(provider,'active')}>Reactivate provider</button>}
      </article>)}
      <label>Selected provider<select value={providerId} onChange={event => setProviderId(event.target.value)}>{providers.map(provider => <option key={provider.id} value={provider.id}>{provider.provider_name}</option>)}</select></label>
      <form className="portal-form" onSubmit={createService}>
        <h4>Add production service</h4><div className="portal-inline-fields">
          <label>Service code<input value={serviceCode} onChange={event => setServiceCode(event.target.value)} required pattern="[a-z0-9][a-z0-9_-]{1,79}" /></label>
          <label>Service name<input value={serviceName} onChange={event => setServiceName(event.target.value)} required /></label>
        </div><button className="portal-primary" type="submit" disabled={busy || !providerId}>Add service</button>
      </form>
      {services.filter(service => service.provider_id === providerId).map(service => <article className="variant-row" key={service.id}>
        <div><strong>{service.name}</strong><small>{service.service_code} · {service.status}</small></div>
        {service.status === 'pending' && <button className="portal-primary" type="button" disabled={busy} onClick={() => void setServiceStatus(service,'active')}>Activate</button>}
        {service.status === 'active' && <button className="portal-danger" type="button" disabled={busy} onClick={() => void setServiceStatus(service,'suspended')}>Suspend</button>}
      </article>)}
      <form className="portal-form" onSubmit={inviteStaff}>
        <h4>Invite provider staff</h4><label>Authenticated user UUID<input value={staffUserId} onChange={event => setStaffUserId(event.target.value)} required placeholder="User ID from member directory" /></label>
        <label>Provider role<select value={staffRole} onChange={event => setStaffRole(event.target.value)}><option value="provider_manager">Provider manager</option><option value="production_operator">Production operator</option><option value="fulfilment_operator">Fulfilment operator</option><option value="read_only">Read only</option></select></label>
        <button className="portal-primary" type="submit" disabled={busy || !providerId}>Invite staff</button>
      </form>
      {staff.filter(row => row.provider_id === providerId).map(row => <div className="variant-row" key={row.id}><div><strong>{row.role.replaceAll('_',' ')}</strong><small>{row.user_id} · {row.status}</small></div>{row.status!=='revoked'&&<button className="portal-danger" type="button" disabled={busy} onClick={()=>void setStaffStatus(row,'revoked')}>Revoke access</button>}</div>)}
      <form className="portal-form" onSubmit={createLocation}>
        <h4>Add pickup point</h4><label>Location label<input value={locationLabel} onChange={event => setLocationLabel(event.target.value)} required /></label>
        <label>Address / town<input value={locationAddress} onChange={event => setLocationAddress(event.target.value)} required /></label>
        <button className="portal-primary" type="submit" disabled={busy || !providerId}>Add pickup point</button>
      </form>
      <p className="portal-footnote">Provider approval, staff roles, service activation and pickup locations are controlled by platform-admin RPCs. Invited staff must sign in and accept. No production order is dispatched by these controls.</p>
    </div>

    <div className="admin-panel">
      <div className="portal-subheading"><div><p className="eyebrow">PLATFORM FEE POLICY</p><h3>Versioned service fee</h3></div></div>
      <form className="portal-form" onSubmit={createFeePolicy}>
        <div className="portal-inline-fields">
          <label>Version<input type="number" min="1" step="1" value={feeVersion} onChange={event => setFeeVersion(event.target.value)} required /></label>
          <label>Rate (basis points)<input type="number" min="0" max="10000" step="1" value={feeBasisPoints} onChange={event => setFeeBasisPoints(event.target.value)} required placeholder="Enter reviewed rate" /></label>
        </div>
        <label>Effective from<input type="date" value={feeEffectiveFrom} onChange={event => setFeeEffectiveFrom(event.target.value)} required /></label>
        <button className="portal-primary" type="submit" disabled={busy}>Create fee policy draft</button>
      </form>
      {feePolicies.map(policy => <article className="variant-row" key={policy.id}>
        <div><strong>{policy.policy_key} · v{policy.version}</strong><small>{policy.fee_basis_points} bps · {policy.status} · from {new Date(policy.effective_from).toLocaleDateString()}</small></div>
        {policy.status === 'draft' && <button className="portal-primary" type="button" disabled={busy} onClick={() => void approveFeePolicy(policy)}>Approve (second admin)</button>}
        {policy.status === 'approved' && <button className="portal-danger" type="button" disabled={busy} onClick={() => void retireFeePolicy(policy)}>Retire</button>}
      </article>)}
      <p className="portal-footnote">No fee rate is preselected. Draft creation and approval require different administrators. Existing paid-order snapshots are not recalculated.</p>
    </div>

    <div className="admin-panel">
      <div className="portal-subheading"><div><p className="eyebrow">REFUNDS & DISPUTES</p><h3>Case review</h3></div></div>
      <h4>Refund requests</h4>
      {refunds.filter(refund => refund.status === 'requested').length === 0 ? <p className="portal-empty">No pending refund requests.</p> : refunds.filter(refund => refund.status === 'requested').map(refund => <article className="review-card" key={refund.id}>
        <strong>{refund.currency} {(refund.amount_minor / 100).toFixed(2)} · {refund.reason_code}</strong><small>Order {refund.order_id}</small>
        <div className="review-actions"><button className="portal-primary" type="button" disabled={busy} onClick={() => void decideRefund(refund,true)}>Approve refund</button><button className="portal-danger" type="button" disabled={busy} onClick={() => void decideRefund(refund,false)}>Cancel request</button></div>
      </article>)}
      <h4>Open disputes</h4>
      {disputes.filter(dispute => ['open','investigating'].includes(dispute.status)).length === 0 ? <p className="portal-empty">No open disputes.</p> : disputes.filter(dispute => ['open','investigating'].includes(dispute.status)).map(dispute => <article className="review-card" key={dispute.id}>
        <strong>{dispute.case_type.replaceAll('_',' ')} · order {dispute.order_id}</strong><p>{dispute.description}</p>
        <label>Resolution code<input value={resolutionCodes[dispute.id] ?? ''} onChange={event => setResolutionCodes(rows => ({ ...rows, [dispute.id]: event.target.value }))} required /></label>
        <div className="review-actions"><button className="portal-primary" type="button" disabled={busy} onClick={() => void resolveDispute(dispute,'resolved')}>Resolve</button><button className="portal-danger" type="button" disabled={busy} onClick={() => void resolveDispute(dispute,'rejected')}>Reject</button></div>
      </article>)}
      <p className="portal-footnote">Refund approval is separate from provider execution. Provider results must be reconciled through the trusted service workflow. Dispute decisions are audited and generate member notifications through the outbox.</p>
    </div>


    <div className="admin-panel">
      <div className="portal-subheading"><div><p className="eyebrow">FINANCE CONTROL</p><h3>Reconciliation and ledger overview</h3></div><span className="portal-count">{financeHolds.length} open holds</span></div>
      <h4>Open reconciliation holds</h4>
      {financeHolds.length===0?<p className="portal-empty">No open finance holds.</p>:financeHolds.map(hold=><article className="variant-row" key={hold.id}><div><strong>{hold.hold_code.replaceAll('_',' ')}</strong><small>Order {hold.order_id} · opened {new Date(hold.created_at).toLocaleString()}</small></div><span className="review-status">HELD</span></article>)}
      <h4>Recent creator earnings</h4>
      {earnings.length===0?<p className="portal-empty">No creator earnings have been posted.</p>:<div className="portal-table-wrap"><table className="portal-table"><thead><tr><th>Creator</th><th>Entitlement</th><th>Status</th><th>Eligible</th></tr></thead><tbody>{earnings.map(row=><tr key={row.id}><td>{row.creator_id.slice(0,8)}…</td><td>{row.currency} {(row.creator_entitlement_minor/100).toFixed(2)}</td><td>{row.status}</td><td>{new Date(row.eligible_at).toLocaleDateString()}</td></tr>)}</tbody></table></div>}
      <h4>Recent balanced ledger transactions</h4>
      {ledgerTransactions.length===0?<p className="portal-empty">No ledger transactions have been posted.</p>:<div className="portal-table-wrap"><table className="portal-table"><thead><tr><th>Type</th><th>Source</th><th>Effective</th><th>Status</th></tr></thead><tbody>{ledgerTransactions.map(row=><tr key={row.id}><td>{row.transaction_type}</td><td>{row.source_type}</td><td>{new Date(row.effective_at).toLocaleString()}</td><td>{row.status}</td></tr>)}</tbody></table></div>}
      <h4>Payout item status</h4>
      {payoutItems.length===0?<p className="portal-empty">No payout items have been prepared.</p>:payoutItems.map(row=><div className="variant-row" key={row.id}><div><strong>KES {(row.eligible_payout_minor/100).toFixed(2)}</strong><small>Creator {row.creator_id.slice(0,8)}… · {row.status}</small></div></div>)}
      <p className="portal-footnote">Order earnings posting and provider-result reconciliation are service-role-only. This dashboard is read-only for ledger and earnings. No financial posting or payout transfer is initiated from the browser.</p>
    </div>

    <div className="admin-panel">
      <div className="portal-subheading"><div><p className="eyebrow">PAYOUT DESTINATION REVIEW</p><h3>Ownership verification</h3></div><span className="portal-count">{destinationReviews.length} pending</span></div>
      {destinationReviews.length===0?<p className="portal-empty">No payout destinations are awaiting verification.</p>:destinationReviews.map(row=><article className="review-card" key={row.destination_id}>
        <strong>{row.provider.replaceAll('_',' ')} · {row.masked_reference}</strong><small>Creator {row.creator_id.slice(0,8)}… · submitted {new Date(row.created_at).toLocaleDateString()}</small>
        <div className="review-actions"><button className="portal-primary" type="button" disabled={busy} onClick={()=>void verifyDestination(row,true,true)}>Verify & set default</button><button className="portal-danger" type="button" disabled={busy} onClick={()=>void verifyDestination(row,false,false)}>Reject</button></div>
      </article>)}
      <p className="portal-footnote">Review ownership evidence outside this screen before approving. Only a masked destination reference is shown. Verification does not initiate or authorize a payout transfer by itself.</p>
    </div>
    <div className="admin-panel">
      <div className="portal-subheading"><div><p className="eyebrow">CREATOR PAYOUTS</p><h3>Preparation and approval</h3></div></div>
      <form className="portal-form" onSubmit={preparePayoutBatch}>
        <label>Scheduled date (15th or month-end)<input type="date" value={payoutDate} onChange={event => setPayoutDate(event.target.value)} required /></label>
        <button className="portal-primary" type="submit" disabled={busy}>Prepare payout batch</button>
      </form>
      {payoutBatches.map(batch => <article className="variant-row" key={batch.id}>
        <div><strong>{batch.schedule_date}</strong><small>{batch.status} · created {batch.created_by?.slice(0,8) ?? 'system'}</small></div>
        {batch.status === 'pending_approval' && <button className="portal-primary" type="button" disabled={busy} onClick={() => void approvePayoutBatch(batch)}>Approve (second admin)</button>}
      </article>)}
      <p className="portal-footnote">Preparation snapshots available earnings and verified payout destinations. Approval is maker-checker. This dashboard does not initiate transfers or activate a payout scheduler.</p>
    </div>

    {message && <p className="portal-message" role="status">{message}</p>}
  </section>;
}
