import assert from "node:assert/strict";
import { randomUUID, createHash } from "node:crypto";
import { createClient } from "@supabase/supabase-js";
const url=process.env.SUPABASE_URL||process.env.API_URL, anon=process.env.SUPABASE_ANON_KEY||process.env.ANON_KEY, service=process.env.SUPABASE_SERVICE_ROLE_KEY||process.env.SERVICE_ROLE_KEY;
assert(url&&anon&&service,"Local Supabase URL and keys are required.");
const fnUrl=process.env.MEDIA_FUNCTION_URL||`${url}/functions/v1/admin-publish-product-media`;
const db=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}});
const suffix=randomUUID().slice(0,8), password=`KP-media-${randomUUID()}-Aa9!`, users=[], products=[], src=[], dst=[];
const png=Buffer.from("89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000b49444154789c636000020000050001a5f645400000000049454e44ae426082","hex");
let originalSourceBucket;
const sha=b=>createHash("sha256").update(b).digest("hex");
async function user(label){const email=`kp-media-${label}-${suffix}@example.test`;const {data,error}=await db.auth.admin.createUser({email,password,email_confirm:true});if(error||!data.user)throw Error(error?.message||"missing user");users.push(data.user.id);const client=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false}});const login=await client.auth.signInWithPassword({email,password});if(login.error)throw login.error;return {user:data.user,token:login.data.session.access_token};}
async function product(owner,label,override){const {data,error}=await db.from("products").insert({creator_id:owner.user.id,slug:`media-${label}-${suffix}`,name:`Media ${label}`,description:"Disposable Edge Function test.",product_type:"physical",status:"draft",currency:"KES",base_price_minor:1000}).select("id").single();if(error||!data)throw Error(error?.message||"missing product");products.push(data.id);const path=override||`${owner.user.id}/${data.id}/${label}.png`;const m=await db.from("product_media").insert({product_id:data.id,storage_path:path,alt_text:label,sort_order:0,is_primary:true});if(m.error)throw m.error;
 // Satisfy the real publication guard with a temporary public object, then remove it so the function test starts with a private-only source.
 const seed=await db.storage.from("kp-product-media-public").upload(path,new Blob([png],{type:"image/png"}),{contentType:"image/png",upsert:false});if(seed.error)throw seed.error;dst.push(path);
 const p=await db.from("products").update({status:"published",published_at:new Date().toISOString()}).eq("id",data.id);if(p.error)throw p.error;
 const rm=await db.storage.from("kp-product-media-public").remove([path]);if(rm.error)throw rm.error;dst.splice(dst.indexOf(path),1);
 return {id:data.id,path};}
async function put(bucket,path,bytes){const {error}=await db.storage.from(bucket).upload(path,new Blob([bytes],{type:"image/png"}),{contentType:"image/png",upsert:false});if(error)throw error;(bucket==="kp-product-media"?src:dst).push(path);}
async function call(token,ids){return fetch(fnUrl,{method:"POST",headers:{"Content-Type":"application/json",...(token?{Authorization:`Bearer ${token}`}:{})},body:JSON.stringify({product_ids:ids})});}
try{
 const admin=await user("admin"), member=await user("member"), creator=await user("creator");
 let x=await db.from("platform_admins").insert({user_id:admin.user.id});if(x.error)throw Error("grant test admin: "+x.error.message);
 x=await db.from("creator_memberships").insert({user_id:creator.user.id,status:"active"});if(x.error)throw x.error;
 x=await db.from("creator_profiles").insert({user_id:creator.user.id,slug:`media-test-${suffix}`,display_name:"Media test creator",bio:"Disposable fixture"});if(x.error)throw x.error;
 assert.equal((await call(null,[])).status,401);
 assert.equal((await call(member.token,[])).status,403);
 const bucket=await db.storage.getBucket("kp-product-media");if(bucket.error)throw bucket.error;originalSourceBucket=bucket.data;
 const bucketUpdate=await db.storage.updateBucket("kp-product-media",{public:false,fileSizeLimit:6*1024*1024,allowedMimeTypes:["image/jpeg","image/png","image/webp","image/avif","text/plain"]});if(bucketUpdate.error)throw bucketUpdate.error;
 const good=await product(creator,"good"), same=await product(creator,"same"), conflict=await product(creator,"conflict"), missing=await product(creator,"missing"), bad=await product(creator,"bad","wrong-owner/not-a-product/unsafe.png"), wrongType=await product(creator,"wrongtype"), tooLarge=await product(creator,"toolarge");
 const ids=[good.id,same.id,conflict.id,missing.id,bad.id,wrongType.id,tooLarge.id];
 await put("kp-product-media",good.path,png);await put("kp-product-media",same.path,png);await put("kp-product-media",conflict.path,png);
 const textUpload=await db.storage.from("kp-product-media").upload(wrongType.path,new Blob(["not an image"],{type:"text/plain"}),{contentType:"text/plain",upsert:false});if(textUpload.error)throw textUpload.error;src.push(wrongType.path);
 const largeBytes=Buffer.alloc(5*1024*1024+1,7);
 const largeUpload=await db.storage.from("kp-product-media").upload(tooLarge.path,new Blob([largeBytes],{type:"image/png"}),{contentType:"image/png",upsert:false});if(largeUpload.error)throw largeUpload.error;src.push(tooLarge.path);
 await put("kp-product-media-public",same.path,png);
 const different=Buffer.from("do-not-overwrite-this-public-object");await put("kp-product-media-public",conflict.path,different);
 const response=await call(admin.token,ids);assert.equal(response.status,200);const body=await response.json(), outcomes=new Map(body.results.map(r=>[r.product_id,r]));
 assert.equal(outcomes.get(good.id)?.outcome,"copied");assert.equal(outcomes.get(same.id)?.outcome,"already_present");assert.equal(outcomes.get(conflict.id)?.error,"destination_conflict");assert.equal(outcomes.get(missing.id)?.error,"source_download_failed");assert.equal(outcomes.get(bad.id)?.error,"invalid_source_path");
 const goodFile=await db.storage.from("kp-product-media-public").download(good.path);if(goodFile.error)throw goodFile.error;assert.equal(sha(Buffer.from(await goodFile.data.arrayBuffer())),sha(png));
 // Verify the published copy is genuinely public over HTTP, without an API key or session.
 const encodedGoodPath=good.path.split("/").map(encodeURIComponent).join("/");
 const publicHttp=await fetch(`${url}/storage/v1/object/public/kp-product-media-public/${encodedGoodPath}`);
 assert.equal(publicHttp.status,200,"anonymous visitor can fetch the published product image");
 assert.equal(sha(Buffer.from(await publicHttp.arrayBuffer())),sha(png),"anonymous public response contains the exact published image bytes");

 // The original staging object must remain private to unauthenticated visitors.
 const privateHttp=await fetch(`${url}/storage/v1/object/kp-product-media/${encodedGoodPath}`);
 assert([400,401,403,404].includes(privateHttp.status),`anonymous visitor cannot fetch private staging media (received ${privateHttp.status})`);

 // A draft product is deliberately excluded from publication, even when an admin requests its ID.
 const draftInsert=await db.from("products").insert({creator_id:creator.user.id,slug:`media-draft-${suffix}`,name:"Unpublished media",description:"Private fixture",product_type:"physical",status:"draft",currency:"KES",base_price_minor:1000}).select("id").single();
 if(draftInsert.error||!draftInsert.data)throw Error(draftInsert.error?.message||"missing draft product");
 products.push(draftInsert.data.id);
 const draftPath=`${creator.user.id}/${draftInsert.data.id}/draft.png`;
 const draftMedia=await db.from("product_media").insert({product_id:draftInsert.data.id,storage_path:draftPath,alt_text:"draft",sort_order:0,is_primary:true});
 if(draftMedia.error)throw draftMedia.error;
 await put("kp-product-media",draftPath,png);
 const draftResponse=await call(admin.token,[draftInsert.data.id]);
 assert.equal(draftResponse.status,200);
 assert.equal((await draftResponse.json()).results.length,0,"draft product must never be selected for public publication");
 const encodedDraftPath=draftPath.split("/").map(encodeURIComponent).join("/");
 const draftPublicHttp=await fetch(`${url}/storage/v1/object/public/kp-product-media-public/${encodedDraftPath}`);
 assert.notEqual(draftPublicHttp.status,200,"unpublished product image must not be publicly readable");

 const conflictFile=await db.storage.from("kp-product-media-public").download(conflict.path);if(conflictFile.error)throw conflictFile.error;assert.equal(sha(Buffer.from(await conflictFile.data.arrayBuffer())),sha(different),"existing destination must remain unchanged");
 const {data:audits,error:auditError}=await db.from("kp_product_media_publication_audit").select("product_id,outcome,sha256,byte_size").in("product_id",ids);if(auditError)throw auditError;const byId=new Map(audits.map(a=>[a.product_id,a]));
 assert.equal(byId.get(good.id)?.outcome,"copied");assert.equal(byId.get(good.id)?.sha256,sha(png));assert.equal(byId.get(same.id)?.outcome,"already_present");
 for(const id of [conflict.id,missing.id,bad.id])assert.equal(byId.get(id)?.outcome,"failed");
 assert.equal(byId.get(missing.id)?.sha256,null);assert.equal(byId.get(bad.id)?.byte_size,null);assert.equal(byId.get(wrongType.id)?.sha256,null);assert.equal(byId.get(tooLarge.id)?.byte_size,null);
 const repeat=await call(admin.token,[good.id]);assert.equal(repeat.status,200);assert.equal((await repeat.json()).results[0]?.outcome,"already_present");
 console.log("PASS: real Edge Function HTTP auth, admin authorization, copy, identical-object idempotency, conflict/no-overwrite, missing source, invalid path, unsupported MIME, oversize, audit and hashes.");
}finally{
 if(originalSourceBucket)await db.storage.updateBucket("kp-product-media",{public:originalSourceBucket.public,fileSizeLimit:originalSourceBucket.file_size_limit,allowedMimeTypes:originalSourceBucket.allowed_mime_types});
 for(const p of src)await db.storage.from("kp-product-media").remove([p]);for(const p of dst)await db.storage.from("kp-product-media-public").remove([p]);
 if(products.length)await db.from("products").delete().in("id",products);
 for(const id of users){await db.from("platform_admins").delete().eq("user_id",id);await db.auth.admin.deleteUser(id);}
}