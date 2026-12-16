'use strict';
const app=document.querySelector('#app'), notice=document.querySelector('#notice');
const cfg=window.AGENDATECH_CONFIG; let token=sessionStorage.getItem('pcpi')||'', me, equipment=[], slots=[], reservations=[], teachers=[], month=0, chosen='2027-01-01';
const term='Declaro estar ciente de que, ao retirar o equipamento na Sala de Planejamento ou utilizar o espaço reservado, assumo a responsabilidade por sua conservação e utilização adequada, comprometendo-me a devolver o equipamento ou entregar o espaço em boas condições após o uso.';
const esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const field=(name,label,type='text',required=true,value='')=>`<label>${label}<input name="${name}" type="${type}" ${required?'required':''} value="${esc(value)}"></label>`;
const btn=(label)=>`<button class="primary">${label}</button>`;
const panel=(title,body)=>`<section class="panel"><h2>${title}</h2>${body}</section>`;
const msg=x=>{notice.textContent=x;};
async function api(action,payload={}){const r=await fetch(cfg.url+'/rest/v1/rpc/pcpi_api',{method:'POST',headers:{apikey:cfg.key,'Content-Type':'application/json'},body:JSON.stringify({action,payload,session_token:token})});const d=await r.json();if(!r.ok||d.error)throw Error(d.error||d.message||'Falha de conexão');return d;}
function bind(id,fn){
 const form=document.getElementById(id); if(!form)return;
 const feedback=document.createElement('p'); feedback.setAttribute('role','status'); feedback.setAttribute('aria-live','polite'); form.append(feedback);
 form.addEventListener('submit',async e=>{e.preventDefault();const b=form.querySelector('button.primary');b.disabled=true;feedback.textContent='Aguarde...';notice.textContent='';try{await fn(Object.fromEntries(new FormData(form)));feedback.textContent=notice.textContent||'Operação concluída.';feedback.style.color='#86efac';}catch(err){msg(err.message);feedback.textContent=err.message;feedback.style.color='#fda4af';}finally{b.disabled=false;}});
}
const passwordRules = p => [p.length === 8, /[A-Z]/.test(p), /[a-z]/.test(p), /[0-9]/.test(p), /[!-/:-@[-`{-~]/.test(p), !/\s/.test(p)];
function passwordFields(){return `<label>Nova senha (8 caracteres)<input name="password" type="password" required minlength="8" maxlength="8" autocomplete="new-password"></label><label>Confirme sua senha<input name="confirmation" type="password" required minlength="8" maxlength="8" autocomplete="new-password"></label><small>Use exatamente 8 caracteres, com maiúscula, minúscula, número e símbolo (ex.: ! @ # $), sem espaços.</small>`;}
function validatePassword(p){if(!passwordRules(p.password).every(Boolean))throw Error('A senha não atende aos requisitos de segurança.');if(p.password!==p.confirmation)throw Error('As senhas não coincidem.');delete p.confirmation;}
function wirePasswords(){app.querySelectorAll('input[name="password"], input[name="confirmation"]').forEach(input=>{if(input.maxLength===8){input.addEventListener('input',()=>{if(input.value.length>8)input.value=input.value.slice(0,8);});}if(input.dataset.toggle)return;input.dataset.toggle='1';const b=document.createElement('button');b.type='button';b.textContent='Mostrar senha';b.setAttribute('aria-pressed','false');input.after(b);b.onclick=()=>{const show=input.type==='password';input.type=show?'text':'password';b.textContent=show?'Ocultar senha':'Mostrar senha';b.setAttribute('aria-pressed',String(show));};});}
function login(){
 app.innerHTML=panel('Entrar',`<form id="login">${field('cpf','CPF')}${field('password','Senha','password')}${btn('Entrar')}</form><button type="button" id="forgot">Esqueci minha senha</button>`)+panel('Cadastro de professor',`<form id="register">${field('name','Nome completo')}${field('cpf','CPF')}${field('email','E-mail obrigatório','email')}${field('phone','Telefone (opcional)','tel',false)}${field('invite','Código fornecido pela escola','password')}${passwordFields()}${btn('Criar minha conta')}</form>`);
 wirePasswords();
 document.querySelector('#forgot').onclick=()=>msg('Solicite uma senha provisória à administradora da escola. Não envie sua senha atual.');
 bind('login',async p=>{token=(await api('login',p)).token;sessionStorage.setItem('pcpi',token);msg('');await start();});
 bind('register',async p=>{validatePassword(p);await api('register',p);document.querySelector('#register').reset();msg('Cadastro realizado! Entre com seu CPF e a senha escolhida.');});
}
async function start(){if(!token){login();return;}try{me=await api('me');}catch(e){token='';sessionStorage.removeItem('pcpi');login();msg(e.message);return;}if(me.temporary){app.innerHTML=panel('Primeiro acesso – altere sua senha',`<form id="password">${passwordFields()}${btn('Salvar senha')}</form><button id="exit">Sair</button>`);wirePasswords();bind('password',async p=>{validatePassword(p);await api('password',p);await start();});document.querySelector('#exit').onclick=logout;return;}await refresh();}
async function logout(){try{await api('logout');}finally{token='';sessionStorage.removeItem('pcpi');login();}}
const admin=()=>me.role==='ADMIN';
async function refresh(){[equipment,slots,reservations]=await Promise.all([api('equipment'),api('availability'),api('reservations')]);if(admin())teachers=await api('teachers');render();}
const opts=()=>equipment.filter(e=>e.active).map(e=>`<option value="${e.id}">${esc(e.name)}</option>`).join('');
const lessons=()=>Array.from({length:6},(_,i)=>`<option value="${i+1}">${i+1}ª aula</option>`).join('');
function calendar(){let html='';for(let i=0;i<12;i++)html+=`<button type="button" data-month="${i}">${new Date(2027,i,1).toLocaleDateString('pt-BR',{month:'short'})}</button>`;let days='';for(let i=0;i<new Date(2027,month,1).getDay();i++)days+='<span></span>';for(let d=1;d<=new Date(2027,month+1,0).getDate();d++){let date=`2027-${String(month+1).padStart(2,'0')}-${String(d).padStart(2,'0')}`;days+=`<button class="${date===chosen?'selected':''}" data-day="${date}">${d}</button>`;}return `<div class="months">${html}</div><h3>${new Date(2027,month,1).toLocaleDateString('pt-BR',{month:'long'})}</h3><div class="calendar">${['D','S','T','Q','Q','S','S'].map(x=>`<strong>${x}</strong>`).join('')}${days}</div>`;}
function render(){app.innerHTML=`<div class="section-heading"><h2>${esc(me.name)} · ${admin()?'Administração':'Professor'}</h2><button id="exit">Sair</button></div>`+(admin()?panel('Visão geral',`<div class="metrics"><div>${teachers.length}<small>Professores</small></div><div>${equipment.length}<small>Recursos</small></div><div>${reservations.filter(r=>r.status==='CONFIRMADA').length}<small>Confirmadas</small></div></div>`):'')+panel('Calendário 2027',`<div id="calendar">${calendar()}</div><p id="free"></p>`)+panel('Nova reserva',`<form id="book"><div class="form-grid"><label>Data<input name="day" type="date" min="2027-01-01" max="2027-12-31" required value="${chosen}"></label><label>Aula<select name="lesson" required>${lessons()}</select></label><label>Recurso<select name="equipment_id" required>${opts()}</select></label>${field('subject','Disciplina')}${field('classroom','Turma')}</div><label class="term"><input type="checkbox" name="accept" value="true" required>${term}</label>${btn('Confirmar reserva')}</form>`)+panel(admin()?'Todos os agendamentos':'Minhas reservas',`<div class="form-grid"><label>Buscar<input id="search" placeholder="Professor, turma, recurso..."></label><label>Data<input id="filterdate" type="date"></label><label>Recurso<select id="filtereq"><option value="">Todos</option>${equipment.map(e=>`<option value="${e.id}">${esc(e.name)}</option>`).join('')}</select></label></div>${admin()?'<button id="csv">Exportar CSV (Excel)</button><button id="print">Imprimir</button>':''}<div id="rows" class="table-wrap"></div>`)+ (admin()?panel('Professores cadastrados',`<div class="table-wrap"><table><thead><tr><th>Nome</th><th>E-mail</th><th>Telefone</th><th>Cadastro</th><th>Situação</th><th>Ações</th></tr></thead><tbody>${teachers.map(t=>`<tr><td>${esc(t.name)}</td><td>${esc(t.email)}</td><td>${esc(t.phone)}</td><td>${esc(String(t.created_at??'').slice(0,10))}</td><td>${t.active===true?'Ativo':t.active===false?'Inativo':'Não informado'}</td><td><button data-reset="${esc(t.id)}">Redefinir senha</button>${typeof t.active==='boolean'?`<button data-teacher-status="${esc(t.id)}" data-active="${!t.active}">${t.active?'Desativar':'Reativar'}</button>`:''}<button data-teacher-delete="${esc(t.id)}">Excluir</button></td></tr>`).join('')}</tbody></table></div>`)+panel('Recursos',`<form id="add">${field('name','Novo recurso')}${btn('Adicionar')}</form>${equipment.map(e=>`<p>${esc(e.name)} — ${e.active?'Ativo':'Inativo'} <button data-eq="${e.id}">Editar</button></p>`).join('')}`)+panel('Bloqueio de manutenção',`<form id="block"><div class="form-grid"><label>Data<input name="day" type="date" min="2027-01-01" max="2027-12-31" required value="${chosen}"></label><label>Aula<select name="lesson" required>${lessons()}</select></label><label>Recurso<select name="equipment_id" required>${opts()}</select></label></div>${btn('Bloquear aula')}</form>`):'')+panel('Meu cadastro',`<form id="profile">${field('name','Nome', 'text',true,me.name)}${field('email','E-mail','email',true,me.email)}${field('phone','Telefone','tel',false,me.phone)}${btn('Salvar dados')}</form><form id="password">${passwordFields()}${btn('Alterar senha')}</form>`);
 wirePasswords();document.querySelector('#exit').onclick=logout;wireCalendar();drawRows();['search','filterdate','filtereq'].forEach(id=>document.getElementById(id).oninput=drawRows);document.querySelector('#book').onchange=e=>{if(e.target.name==='day'&&/^2027-\d{2}-\d{2}$/.test(e.target.value)){chosen=e.target.value;month=Number(chosen.slice(5,7))-1;document.querySelector('#filterdate').value='';document.querySelector('#calendar').innerHTML=calendar();wireCalendar();drawRows();}availability();};availability();bind('book',async p=>{await api('book',p);msg('Reserva confirmada! Termo registrado.');await refresh();});bind('profile',async p=>{await api('profile',p);msg('Dados salvos.');await start();});bind('password',async p=>{validatePassword(p);await api('password',p);document.querySelector('#password').reset();msg('Senha alterada.');});if(admin()){bind('add',async p=>{await api('equipment_save',p);await refresh();});bind('block',async p=>{await api('block',p);msg('Horário bloqueado.');await refresh();});document.querySelector('#csv').onclick=exportCSV;document.querySelector('#print').onclick=()=>print();document.querySelectorAll('[data-reset]').forEach(b=>b.onclick=()=>run(async()=>{if(confirm('Redefinir senha deste professor?')){const r=await api('reset',{uid:b.dataset.reset});prompt('Entregue esta senha provisória ao professor:',r.temporary_password);}}));wireTeacherActions();document.querySelectorAll('[data-eq]').forEach(b=>b.onclick=()=>run(async()=>{const e=equipment.find(x=>x.id==b.dataset.eq);const name=prompt('Nome do recurso',e.name);if(name===null)return;const active=confirm('Manter recurso ativo? OK = sim; Cancelar = desativar.');await api('equipment_save',{id:e.id,name,active});await refresh();}));}}
function wireTeacherActions(){
 if(!admin())return;
 document.querySelectorAll('[data-teacher-status]').forEach(b=>b.onclick=async()=>{
  const t=teachers.find(x=>String(x.id)===b.dataset.teacherStatus);if(!t)return;
  const active=b.dataset.active==='true';
  if(!confirm(`${active?'Reativar':'Desativar'} o cadastro de ${t.name}?`))return;
  b.disabled=true;
  try{await api('teacher_status',{uid:t.id,active});await refresh();msg(active?'Professor reativado.':'Professor desativado.');alert(active?'Professor reativado.':'Professor desativado.');}catch(e){msg(e.message);alert(e.message);}finally{b.disabled=false;}
 });
 document.querySelectorAll('[data-teacher-delete]').forEach(b=>b.onclick=async()=>{
  const t=teachers.find(x=>String(x.id)===b.dataset.teacherDelete);if(!t)return;
  if(!confirm(`Excluir definitivamente o cadastro de ${t.name}? Esta ação pode remover registros vinculados e não pode ser desfeita. Para preservar o histórico, prefira desativar.`))return;
  if(prompt('Para confirmar a exclusão definitiva, digite EXCLUIR:')!=='EXCLUIR')return;
  b.disabled=true;
  try{await api('teacher_delete',{uid:t.id});await refresh();msg('Professor excluído.');alert('Professor excluído.');}catch(e){msg(e.message);alert(e.message);}finally{b.disabled=false;}
 });
}
function selectMonth(next){
 month=next;
 chosen=`2027-${String(month+1).padStart(2,'0')}-01`;
 document.querySelector('#book [name=day]').value=chosen;
 const block=document.querySelector('#block [name=day]');if(block)block.value=chosen;
 const filter=document.querySelector('#filterdate');filter.value='';
 document.querySelector('#calendar').innerHTML=calendar();wireCalendar();availability();drawRows();
}
function wireCalendar(){document.querySelectorAll('[data-month]').forEach(b=>{b.classList.toggle('selected',Number(b.dataset.month)===month);b.onclick=()=>selectMonth(Number(b.dataset.month));});document.querySelectorAll('[data-day]').forEach(b=>b.onclick=()=>{chosen=b.dataset.day;document.querySelector('#book [name=day]').value=chosen;document.querySelector('#calendar').innerHTML=calendar();wireCalendar();availability();});}
function availability(){const f=document.querySelector('#book'),day=f.elements.day.value,lesson=Number(f.elements.lesson.value);const busy=new Set(slots.filter(s=>s.day===day&&s.lesson===lesson).map(s=>s.equipment_id));Array.from(f.elements.equipment_id.options).forEach(o=>o.disabled=busy.has(Number(o.value)));if(f.elements.equipment_id.selectedOptions[0]?.disabled)f.elements.equipment_id.value='';document.querySelector('#free').textContent=`${equipment.filter(e=>e.active&&!busy.has(e.id)).length} recursos disponíveis na ${lesson}ª aula de ${day}.`;}
function filtered(){const q=document.querySelector('#search').value.toLowerCase(),d=document.querySelector('#filterdate').value,e=document.querySelector('#filtereq').value;const prefix=`2027-${String(month+1).padStart(2,'0')}-`;return reservations.filter(r=>String(r.day).startsWith(prefix)&&(!d||r.day===d)&&(!e||r.equipment_id==e)&&[r.teacher,r.equipment,r.subject,r.classroom,r.status].join(' ').toLowerCase().includes(q));}
function drawRows(){const label=new Date(2027,month,1).toLocaleDateString('pt-BR',{month:'long'});const filter=document.querySelector('#filterdate');filter.min=`2027-${String(month+1).padStart(2,'0')}-01`;filter.max=`2027-${String(month+1).padStart(2,'0')}-${new Date(2027,month+1,0).getDate()}`;document.querySelector('#rows').innerHTML=`<h3>Agendamentos de ${label} de 2027</h3>${filtered().length===0?'<p>Nenhum agendamento encontrado neste mês.</p>':''}<table><thead><tr><th>Data</th><th>Aula</th><th>Recurso</th><th>Professor</th><th>Disciplina / Turma</th><th>Situação</th><th>Ações</th></tr></thead><tbody>${filtered().map(r=>`<tr><td>${esc(r.day)}</td><td>${r.lesson}</td><td>${esc(r.equipment)}</td><td>${esc(r.teacher)}</td><td>${esc(r.subject)} / ${esc(r.classroom)}</td><td>${esc(r.status)}</td><td>${admin()&&['CONFIRMADA','MANUTENCAO'].includes(r.status)?`<button data-status="${r.id}" data-value="CANCELADA">Cancelar</button>${r.status==='CONFIRMADA'?`<button data-status="${r.id}" data-value="CONCLUIDA">Concluir</button><button data-edit="${r.id}">Editar</button>`:''}`:''}${r.term?`<button data-term="${r.id}">Termo</button>`:''}</td></tr>`).join('')}</tbody></table>`;document.querySelectorAll('[data-status]').forEach(b=>b.onclick=()=>run(async()=>{if(confirm('Confirmar alteração?')){await api('status',{id:b.dataset.status,status:b.dataset.value});await refresh();}}));document.querySelectorAll('[data-edit]').forEach(b=>b.onclick=()=>run(async()=>{const r=reservations.find(x=>x.id==b.dataset.edit);const day=prompt('Data AAAA-MM-DD',r.day);if(!day)return;const lesson=prompt('Aula (1 a 6)',r.lesson);if(!lesson)return;const equipment_id=prompt('Código do recurso: '+equipment.map(e=>`${e.id}: ${e.name}`).join('; '),r.equipment_id);if(!equipment_id)return;const subject=prompt('Disciplina',r.subject);if(subject===null)return;const classroom=prompt('Turma',r.classroom);if(classroom===null)return;await api('edit',{id:r.id,day,lesson,equipment_id,subject,classroom});await refresh();}));document.querySelectorAll('[data-term]').forEach(b=>b.onclick=()=>{const r=reservations.find(x=>x.id==b.dataset.term);alert(`${r.teacher}\nAceito em: ${r.accepted_at}\n\n${r.term}`);});}
async function run(fn){try{await fn();}catch(e){msg(e.message);}}
function exportCSV(){const quote=v=>'"'+String(v??'').replace(/^[=+\-@\t\r]/,"'$&").replace(/"/g,'""')+'"';const rows=[['Data','Aula','Recurso','Professor','Disciplina','Turma','Situação'],...filtered().map(r=>[r.day,r.lesson,r.equipment,r.teacher,r.subject,r.classroom,r.status])];const url=URL.createObjectURL(new Blob(['\ufeff'+rows.map(r=>r.map(quote).join(';')).join('\r\n')],{type:'text/csv;charset=utf-8'}));const a=document.createElement('a');a.href=url;a.download=`reservas-agendatech-2027-${String(month+1).padStart(2,'0')}.csv`;a.click();URL.revokeObjectURL(url);}
if(!cfg||!cfg.url.startsWith('https://'))msg('Configure o arquivo config.js antes de usar.');else run(start);
// AgendaTech - Cartoes de professores

function teacherCards() {
  if (!me || !admin()) return;

  const section = Array.from(
    app.querySelectorAll('.panel')
  ).find(p =>
    p.querySelector('h2')?.textContent.trim() ===
    'Professores cadastrados'
  );

  if (!section) return;

  section.innerHTML = `
    <h2>Professores cadastrados</h2>

    <div class="teacher-summary">
      <span>Total: ${teachers.length}</span>
      <span>Ativos: ${
        teachers.filter(t => t.active === true).length
      }</span>
      <span>Inativos: ${
        teachers.filter(t => t.active === false).length
      }</span>
    </div>

    <div class="teacher-grid">
      ${teachers.length === 0
        ? '<p class="teacher-empty">Nenhum professor cadastrado.</p>'
        : teachers.map(t => {

          const initials = String(t.name || 'Professor')
            .trim()
            .split(/\s+/)
            .slice(0, 2)
            .map(n => n.charAt(0))
            .join('')
            .toUpperCase();

          const status = t.active === true
            ? 'Ativo'
            : t.active === false
              ? 'Inativo'
              : 'Não informado';

          const statusClass = t.active === true
            ? 'active'
            : t.active === false
              ? 'inactive'
              : 'unknown';

          const date = String(t.created_at || '')
            .slice(0, 10)
            .split('-')
            .reverse()
            .join('/');

          return `
            <article class="teacher-card">

              <div class="teacher-card-header">
                <div class="teacher-avatar">
                  ${esc(initials)}
                </div>

                <div class="teacher-identity">
                  <h3>${esc(t.name)}</h3>
                  <small>Docente cadastrado</small>
                </div>

                <span class="teacher-status ${statusClass}">
                  ${status}
                </span>
              </div>

              <div class="teacher-details">
                <p>
                  <span>✉</span>
                  ${esc(t.email || 'Não informado')}
                </p>

                <p>
                  <span>☎</span>
                  ${esc(t.phone || 'Não informado')}
                </p>

                <p>
                  <span>▣</span>
                  Cadastro: ${esc(date || 'Não informado')}
                </p>
              </div>

              <div class="teacher-actions">

                <button type="button"
                  class="teacher-reset"
                  data-reset="${esc(t.id)}">
                  🔑 Redefinir senha
                </button>

                ${typeof t.active === 'boolean' ? `
                  <button type="button"
                    class="${t.active
                      ? 'teacher-disable'
                      : 'teacher-enable'}"
                    data-teacher-status="${esc(t.id)}"
                    data-active="${!t.active}">
                    ${t.active
                      ? '⊘ Desativar'
                      : '✓ Reativar'}
                  </button>
                ` : ''}

                <button type="button"
                  class="teacher-delete"
                  data-teacher-delete="${esc(t.id)}">
                  🗑 Excluir
                </button>

              </div>
            </article>
          `;
        }).join('')
      }
    </div>
  `;

  section.querySelectorAll('[data-reset]')
    .forEach(b => {
      b.onclick = () => run(async () => {
        if (confirm('Redefinir senha deste professor?')) {
          const r = await api('reset', {
            uid: b.dataset.reset
          });

          prompt(
            'Entregue esta senha provisória ao professor:',
            r.temporary_password
          );
        }
      });
    });

  wireTeacherActions();
}

const originalRenderAgendaTech = render;

render = function () {
  originalRenderAgendaTech();
  teacherCards();
};

if (me && admin()) {
  teacherCards();
}
