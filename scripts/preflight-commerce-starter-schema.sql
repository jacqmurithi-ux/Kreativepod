-- Read-only compatibility preflight for KREATIVE POD PR #18.
-- Run ONLY against a disposable clone of the KREATIVE POD database.
-- This script does not create, alter, grant, revoke, or write any database object.
\set ON_ERROR_STOP on
begin transaction read only;

\echo '=== Clone identity (operator must verify this is the disposable clone) ==='
select current_database() as database_name,
       current_user as connected_role,
       current_setting('server_version') as postgres_version,
       inet_server_addr() as server_address,
       now() as inspected_at;

\echo '=== Required starter objects, columns, types, nullability ==='
with required(table_name, column_name) as (
  values
    ('products','id'),
    ('products','creator_id'),
    ('product_variants','id'),
    ('product_variants','product_id'),
    ('creator_memberships','user_id')
)
select r.table_name, r.column_name,
       format_type(a.atttypid,a.atttypmod) as data_type,
       a.attnotnull as not_null
from required r
left join pg_namespace n on n.nspname='public'
left join pg_class c on c.relnamespace=n.oid and c.relname=r.table_name
left join pg_attribute a on a.attrelid=c.oid and a.attname=r.column_name
                         and a.attnum>0 and not a.attisdropped
order by r.table_name,r.column_name;

do $preflight$
declare
  missing text;
  products_id_type oid;
  products_creator_type oid;
  variants_id_type oid;
  variants_product_type oid;
  memberships_user_type oid;
  dup_count bigint;
  null_count bigint;
  membership_unique boolean;
begin
  with required(table_name,column_name) as (
    values ('products','id'),('products','creator_id'),
           ('product_variants','id'),('product_variants','product_id'),
           ('creator_memberships','user_id')
  )
  select string_agg(r.table_name||'.'||r.column_name, ', ')
    into missing
  from required r
  where not exists (
    select 1 from pg_attribute a
    join pg_class c on c.oid=a.attrelid
    join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname=r.table_name
      and a.attname=r.column_name and a.attnum>0 and not a.attisdropped
  );
  if missing is not null then
    raise exception 'Missing required starter columns: %', missing;
  end if;

  select a.atttypid into products_id_type
  from pg_attribute a join pg_class c on c.oid=a.attrelid
  join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='products'
    and a.attname='id' and a.attnum>0 and not a.attisdropped;
  select a.atttypid into products_creator_type
  from pg_attribute a join pg_class c on c.oid=a.attrelid
  join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='products'
    and a.attname='creator_id' and a.attnum>0 and not a.attisdropped;
  select a.atttypid into variants_id_type
  from pg_attribute a join pg_class c on c.oid=a.attrelid
  join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='product_variants'
    and a.attname='id' and a.attnum>0 and not a.attisdropped;
  select a.atttypid into variants_product_type
  from pg_attribute a join pg_class c on c.oid=a.attrelid
  join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='product_variants'
    and a.attname='product_id' and a.attnum>0 and not a.attisdropped;
  select a.atttypid into memberships_user_type
  from pg_attribute a join pg_class c on c.oid=a.attrelid
  join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='creator_memberships'
    and a.attname='user_id' and a.attnum>0 and not a.attisdropped;

  if products_id_type <> variants_product_type
     or variants_id_type <> products_id_type then
    raise exception 'Product/variant composite FK type mismatch';
  end if;
  if products_creator_type <> memberships_user_type then
    raise exception 'products.creator_id and creator_memberships.user_id types differ';
  end if;

  execute 'select count(*) from (select id from public.products group by id having count(*)>1) d'
    into dup_count;
  if dup_count>0 then raise exception 'products.id has % duplicate groups',dup_count; end if;
  execute 'select count(*) from (select id,creator_id from public.products group by id,creator_id having count(*)>1) d'
    into dup_count;
  if dup_count>0 then raise exception 'products(id,creator_id) has duplicate groups'; end if;
  execute 'select count(*) from (select id,product_id from public.product_variants group by id,product_id having count(*)>1) d'
    into dup_count;
  if dup_count>0 then raise exception 'product_variants(id,product_id) has duplicate groups'; end if;

  execute 'select count(*) from public.products where id is null or creator_id is null'
    into null_count;
  if null_count>0 then raise exception 'products has % null candidate-key rows',null_count; end if;
  execute 'select count(*) from public.product_variants where id is null or product_id is null'
    into null_count;
  if null_count>0 then raise exception 'product_variants has % null candidate-key rows',null_count; end if;
  execute 'select count(*) from public.creator_memberships where user_id is null'
    into null_count;
  if null_count>0 then raise exception 'creator_memberships.user_id has % null rows',null_count; end if;

  select exists (
    select 1 from pg_index i
    join pg_class t on t.oid=i.indrelid
    join pg_namespace n on n.oid=t.relnamespace
    where n.nspname='public' and t.relname='creator_memberships'
      and i.indisunique and i.indisvalid and i.indpred is null
      and (select array_agg(a.attname order by k.ordinality)
           from unnest(i.indkey) with ordinality k(attnum,ordinality)
           join pg_attribute a on a.attrelid=t.oid and a.attnum=k.attnum
           where k.ordinality <= i.indnkeyatts) = array['user_id']::name[]
  ) into membership_unique;
  if not membership_unique then
    raise exception 'creator_memberships.user_id lacks a valid, non-partial unique key required by FK';
  end if;

  -- Existing product/variant references must resolve before any commerce FK is added.
  execute 'select count(*) from public.product_variants v left join public.products p on p.id=v.product_id where p.id is null'
    into dup_count;
  if dup_count>0 then raise exception 'product_variants contains % orphan product references',dup_count; end if;
end
$preflight$;

\echo '=== Existing starter-table RLS state ==='
select n.nspname as schema_name,c.relname as table_name,c.relrowsecurity as rls_enabled,
       c.relforcerowsecurity as force_rls
from pg_class c join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public' and c.relname in ('products','product_variants','creator_memberships')
order by c.relname;

\echo '=== Existing starter-table policies ==='
select schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check
from pg_policies
where schemaname='public'
  and tablename in ('products','product_variants','creator_memberships')
order by tablename,policyname;

\echo '=== Existing starter-table role privileges ==='
select table_name,grantee,privilege_type,is_grantable
from information_schema.role_table_grants
where table_schema='public'
  and table_name in ('products','product_variants','creator_memberships')
  and grantee in ('anon','authenticated','PUBLIC','service_role','postgres')
order by table_name,grantee,privilege_type;

\echo '=== Existing constraints and indexes used by commerce FKs ==='
select c.relname as table_name,co.conname,co.contype,
       pg_get_constraintdef(co.oid) as definition
from pg_constraint co join pg_class c on c.oid=co.conrelid
join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public'
  and c.relname in ('products','product_variants','creator_memberships')
order by c.relname,co.conname;

select t.relname as table_name,i.relname as index_name,
       ix.indisunique,ix.indisvalid,pg_get_indexdef(ix.indexrelid) as definition
from pg_index ix join pg_class t on t.oid=ix.indrelid
join pg_class i on i.oid=ix.indexrelid
join pg_namespace n on n.oid=t.relnamespace
where n.nspname='public'
  and t.relname in ('products','product_variants','creator_memberships')
order by t.relname,i.relname;

\echo '=== Dependency and migration-order assumptions ==='
select ext.extname,ext.extversion
from pg_extension ext order by ext.extname;
select n.nspname,c.relname,co.conname,co.contype,
       pg_get_constraintdef(co.oid) as definition
from pg_constraint co join pg_class c on c.oid=co.conrelid
join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public'
  and c.relname in ('products','product_variants','creator_memberships')
order by c.relname,co.conname;

commit;
\echo 'READ-ONLY COMPATIBILITY PREFLIGHT PASSED'
