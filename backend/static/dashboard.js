// Tokens stay in memory, never in URLs or browser storage.
let auth, config, rows=[], loading=false, generation=0;
const $=id=>document.getElementById(id);
async function json(url, options={}) {
 const r=await fetch(url,options); const data=await r.json();
 if(!r.ok) throw new Error(data.error_description||data.msg||data.error||`HTTP ${r.status}`);
 if(data.access_token && !data.expires_at) data.expires_at=Math.floor(Date.now()/1000)+(data.expires_in||3600);
 return data;
}
async function token(){
 if(!auth) throw new Error('Sign in first.');
 if(Date.now()>=auth.expires_at*1000-60000){
  auth=await json(config.url+'/auth/v1/token?grant_type=refresh_token',{method:'POST',headers:{apikey:config.key,'Content-Type':'application/json'},body:JSON.stringify({refresh_token:auth.refresh_token})});
 }
 return auth.access_token;
}
async function load(){
 if(loading)return; loading=true; const current=generation;
 $('status').textContent='Loading…'; const collected=[];
 try{
  const bearer=await token();
  for(let offset=0;;offset+=100){
   const p=new URLSearchParams({limit:100,offset});
   if($('mode').value)p.set('mode',$('mode').value);
   if($('condition').value)p.set('condition',$('condition').value);
   const data=await json('/api/admin/sessions?'+p,{headers:{Authorization:'Bearer '+bearer}});
   collected.push(...data.sessions); if(data.sessions.length<100)break;
  }
  if(current!==generation)return;
  rows=collected; $('results').replaceChildren();
  const columns=rows.length?Object.keys(rows[0]):[];
  const head=document.createElement('tr');
  for(const c of columns){const th=document.createElement('th');th.textContent=c;head.append(th);} $('results').append(head);
  for(const row of rows){const tr=document.createElement('tr');for(const c of columns){const td=document.createElement('td');td.textContent=row[c]??'Unknown';tr.append(td);} $('results').append(tr);}
  $('summary').textContent=`${rows.length} sessions. Rates are per session; missing observations remain unknown. Refresh to retrieve new uploads.`;
  $('status').textContent='Results loaded.';
 }catch(e){if(current!==generation)return;rows=[];$('results').replaceChildren();$('summary').textContent='';$('status').textContent=e.message;}finally{loading=false;}
}
$('login').onsubmit=async e=>{e.preventDefault();try{
 config=await json('/auth-config');
 auth=await json(config.url+'/auth/v1/token?grant_type=password',{method:'POST',headers:{apikey:config.key,'Content-Type':'application/json'},body:JSON.stringify({email:$('email').value,password:$('password').value})});
 $('password').value='';$('study').hidden=false;$('login').hidden=true;await load();
}catch(e){$('status').textContent=e.message;}};
$('logout').onclick=()=>{generation++;auth=null;rows=[];$('results').replaceChildren();$('study').hidden=true;$('login').hidden=false;$('status').textContent='Signed out on this browser.';};
$('refresh').onclick=load;
$('export').onclick=()=>{
 if(!rows.length)return;
 const cols=Object.keys(rows[0]);
 const escape=v=>'"'+String(v??'').replace(/^[=+@-]/,"'$&").replaceAll('"','""')+'"';
 const csv=[cols,...rows.map(r=>cols.map(c=>r[c]))].map(r=>r.map(escape).join(',')).join('\r\n');
 const url=URL.createObjectURL(new Blob([csv],{type:'text/csv'}));const a=document.createElement('a');a.href=url;a.download='FocusSignal-study.csv';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
};

setInterval(()=>{if(auth && !document.hidden)load();},30000);
