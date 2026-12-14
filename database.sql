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
