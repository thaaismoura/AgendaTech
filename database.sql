-- Execute em um projeto Supabase novo. Cadastro e login via RPC; tabelas privadas.
create extension if not exists pgcrypto with schema extensions;
create schema if not exists pcpi;
revoke all on schema pcpi from public, anon, authenticated;
create table pcpi.users(id uuid primary key default gen_random_uuid(), cpf text unique not null, name text not null, email text, phone text, password text not null, role text not null default 'PROFESSOR' check(role in ('PROFESSOR','ADMIN')), temporary boolean not null default true, created_at timestamptz default now());
create table pcpi.sessions(token text primary key, uid uuid references pcpi.users on delete cascade, expires timestamptz not null);
create table pcpi.settings(id boolean primary key default true check(id), invite_hash text not null);
create table pcpi.equipment(id bigint generated always as identity primary key, name text unique not null, active boolean default true);
create table pcpi.slots(id bigint generated always as identity primary key, uid uuid references pcpi.users, equipment_id bigint not null references pcpi.equipment, day date not null check(day between '2027-01-01' and '2027-12-31'), lesson int not null check(lesson between 1 and 6), subject text, classroom text, status text not null check(status in ('CONFIRMADA','CANCELADA','CONCLUIDA','MANUTENCAO')), term text, accepted_at timestamptz, created_at timestamptz default now());
create unique index exclusive_slot on pcpi.slots(equipment_id,day,lesson) where status <> 'CANCELADA';
create table pcpi.audit(id bigint generated always as identity primary key, actor uuid, action text, detail jsonb, at timestamptz default now());
create table pcpi.attempts(cpf text primary key, count int not null, since timestamptz not null);
insert into pcpi.equipment(name) values ('Projetor 01'),('Projetor 02'),('Projetor 03'),('Projetor 04'),('Datashow 01'),('Datashow 02'),('Caixa de som 01'),('Extensao 01'),('Extensao 02'),('Sala de Tecnologia'),('Laboratório de Ciências');
create function pcpi.valid_cpf(c text) returns boolean language plpgsql immutable as $$
declare s int; d int; i int; j int; begin
if c !~ '^[0-9]{11}$' or c = repeat(left(c,1),11) then return false; end if;
for j in 9..10 loop s:=0; for i in 1..j loop s:=s+substring(c,i,1)::int*(j+2-i); end loop; d:=(s*10)%11; if d=10 then d:=0; end if; if d<>substring(c,j+1,1)::int then return false; end if; end loop; return true; end $$;
create function public.pcpi_api(action text, payload jsonb default '{}', session_token text default '') returns jsonb language plpgsql security definer set search_path = pg_catalog, pcpi, extensions as $$
declare u pcpi.users%rowtype; c text; p text; t text; a boolean; n int; sid bigint; eid bigint; dy date; ls int; st text; result jsonb; term_text constant text := 'Declaro estar ciente de que, ao retirar o equipamento na Sala de Planejamento ou utilizar o espaço reservado, assumo a responsabilidade por sua conservação e utilização adequada, comprometendo-me a devolver o equipamento ou entregar o espaço em boas condições após o uso.';
begin
c:=regexp_replace(coalesce(payload->>'cpf',''),'[^0-9]','','g');
if action='register' then
 if not exists(select 1 from pcpi.settings where invite_hash=encode(digest(coalesce(payload->>'invite',''),'sha256'),'hex')) then return jsonb_build_object('error','Código de cadastro inválido.'); end if;
 if not pcpi.valid_cpf(c) or length(trim(coalesce(payload->>'name',''))) not between 3 and 120 then return jsonb_build_object('error','Nome ou CPF inválido.'); end if;
 p:=encode(gen_random_bytes(12),'hex');
 insert into pcpi.users(cpf,name,email,phone,password) values(c,trim(payload->>'name'),left(payload->>'email',200),left(payload->>'phone',40),crypt(p,gen_salt('bf',12)));
 return jsonb_build_object('temporary_password',p);
elsif action='login' then
 if length(c)<>11 then return jsonb_build_object('error','Credenciais inválidas.'); end if;
 insert into pcpi.attempts values(c,1,now()) on conflict(cpf) do update set count=case when attempts.since<now()-interval '15 minutes' then 1 else attempts.count+1 end,since=case when attempts.since<now()-interval '15 minutes' then now() else attempts.since end returning count into n;
 if n>8 then return jsonb_build_object('error','Muitas tentativas. Aguarde 15 minutos.'); end if;
 select * into u from pcpi.users where cpf=c;
 if u.id is null or length(coalesce(payload->>'password',''))>72 or crypt(coalesce(payload->>'password',''),u.password)<>u.password then return jsonb_build_object('error','Credenciais inválidas.'); end if;
 delete from pcpi.attempts where cpf=c; delete from pcpi.sessions where expires<now();
 t:=encode(gen_random_bytes(32),'hex'); insert into pcpi.sessions values(encode(digest(t,'sha256'),'hex'),u.id,now()+interval '8 hours'); return jsonb_build_object('token',t);
end if;
select users.* into u from pcpi.users join pcpi.sessions s on s.uid=users.id where s.token=encode(digest(coalesce(session_token,''),'sha256'),'hex') and s.expires>now();
if u.id is null then return jsonb_build_object('error','Sessão inválida. Entre novamente.'); end if;
a:=u.role='ADMIN';
if action='logout' then delete from pcpi.sessions where token=encode(digest(session_token,'sha256'),'hex'); return '{}'::jsonb; end if;
if action='me' then return to_jsonb(u)-'password'; end if;
if action='password' then
 p:=payload->>'password'; if p is null or length(p)<10 or octet_length(p)>72 or crypt(p,u.password)=u.password then return jsonb_build_object('error','Use uma senha nova de 10 a 72 bytes.'); end if;
 update pcpi.users set password=crypt(p,gen_salt('bf',12)),temporary=false where id=u.id; delete from pcpi.sessions where uid=u.id and token<>encode(digest(session_token,'sha256'),'hex'); return '{}'::jsonb;
end if;
if u.temporary then return jsonb_build_object('error','Altere a senha provisória primeiro.'); end if;
if action='profile' then update pcpi.users set name=trim(payload->>'name'),email=left(payload->>'email',200),phone=left(payload->>'phone',40) where id=u.id and length(trim(payload->>'name')) between 3 and 120; return '{}'::jsonb;
elsif action='equipment' then return coalesce((select jsonb_agg(to_jsonb(e) order by name) from pcpi.equipment e where active or a),'[]');
elsif action='availability' then return coalesce((select jsonb_agg(jsonb_build_object('equipment_id',equipment_id,'day',day,'lesson',lesson)) from pcpi.slots where status<>'CANCELADA'),'[]');
elsif action='reservations' then return coalesce((select jsonb_agg(to_jsonb(s)||jsonb_build_object('equipment',e.name,'teacher',v.name) order by day,lesson) from pcpi.slots s join pcpi.equipment e on e.id=s.equipment_id left join pcpi.users v on v.id=s.uid where a or s.uid=u.id),'[]');
elsif action='teachers' and a then return coalesce((select jsonb_agg(to_jsonb(v)-'password'-'cpf' order by name) from pcpi.users v where role='PROFESSOR'),'[]');
elsif action='reset' and a then p:=encode(gen_random_bytes(12),'hex'); update pcpi.users set password=crypt(p,gen_salt('bf',12)),temporary=true where id=(payload->>'uid')::uuid and role='PROFESSOR'; delete from pcpi.sessions where uid=(payload->>'uid')::uuid; insert into pcpi.audit(actor,action,detail) values(u.id,action,jsonb_build_object('uid',payload->>'uid')); return jsonb_build_object('temporary_password',p);
elsif action='equipment_save' and a then if payload->>'id' is null then insert into pcpi.equipment(name) values(trim(payload->>'name')); else update pcpi.equipment set name=trim(payload->>'name'),active=(payload->>'active')::boolean where id=(payload->>'id')::bigint; end if;
elsif action in ('book','edit','block') then
 if action<>'book' and not a then return jsonb_build_object('error','Sem permissão.'); end if;
 eid:=(payload->>'equipment_id')::bigint; dy:=(payload->>'day')::date; ls:=(payload->>'lesson')::int;
 perform 1 from pcpi.equipment where id=eid and active for update; if not found then return jsonb_build_object('error','Recurso indisponível.'); end if;
 if action='book' then if payload->>'accept'<>'true' or payload->>'accept' is null or length(trim(coalesce(payload->>'subject','')))=0 or length(trim(coalesce(payload->>'classroom','')))=0 then return jsonb_build_object('error','Preencha os dados e aceite o termo.'); end if;
 insert into pcpi.slots(uid,equipment_id,day,lesson,subject,classroom,status,term,accepted_at) values(u.id,eid,dy,ls,left(payload->>'subject',100),left(payload->>'classroom',60),'CONFIRMADA',term_text,now());
 elsif action='block' then insert into pcpi.slots(equipment_id,day,lesson,status) values(eid,dy,ls,'MANUTENCAO');
 else update pcpi.slots set equipment_id=eid,day=dy,lesson=ls,subject=left(payload->>'subject',100),classroom=left(payload->>'classroom',60) where id=(payload->>'id')::bigint and status='CONFIRMADA'; end if;
elsif action='status' and a then st:=payload->>'status'; if st not in ('CANCELADA','CONCLUIDA') then return jsonb_build_object('error','Situação inválida.'); end if; update pcpi.slots set status=st where id=(payload->>'id')::bigint and status in ('CONFIRMADA','MANUTENCAO');
else return jsonb_build_object('error','Ação não permitida.'); end if;
if a then insert into pcpi.audit(actor,action,detail) values(u.id,action,payload-'password'-'invite'); end if;
return '{}'::jsonb;
exception when unique_violation then return jsonb_build_object('error','Registro duplicado ou equipamento já reservado neste horário.'); when check_violation or invalid_text_representation or not_null_violation then return jsonb_build_object('error','Dados inválidos.'); end $$;
revoke all on function public.pcpi_api(text,jsonb,text) from public;
grant execute on function public.pcpi_api(text,jsonb,text) to anon, authenticated;
-- CONFIGURACAO OBRIGATORIA: execute separadamente, substituindo os valores.
-- insert into pcpi.settings(invite_hash) values(encode(extensions.digest('CODIGO_PRIVADO_FORTE','sha256'),'hex'));
-- insert into pcpi.users(cpf,name,password,role) values('CPF_REAL_SEM_PONTOS','Thaís Cristina de Almeida Moura',extensions.crypt('SENHA_PROVISORIA_FORTE',extensions.gen_salt('bf',12)),'ADMIN');
