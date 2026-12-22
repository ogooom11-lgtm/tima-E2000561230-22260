import { DatabaseSync } from 'node:sqlite';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import {generateKeyPairSync,verify} from 'node:crypto';
import worker from './worker.js';

const db=new DatabaseSync(':memory:');
db.exec(readFileSync(new URL('./migrations/0001_initial.sql',import.meta.url),'utf8'));
let now=1800000000;
db.function('unixepoch',()=>now);
function prepare(s,args=[]) {
  const st=db.prepare(s);
  return {
    bind:(...a)=>prepare(s,a),first:()=>st.get(...args),
    run:()=>({results:st.all(...args),meta:db.prepare('SELECT changes() AS changes').get()})
  };
}
const {privateKey,publicKey}=generateKeyPairSync('ed25519');
const env={DB:{prepare,batch(list){
  db.exec('BEGIN');
  try {const rows=list.map(x=>x.run());db.exec('COMMIT');return rows;}
  catch(e){db.exec('ROLLBACK');console.error(e);throw e;}
}},LICENSE_PRIVATE_KEY:privateKey.export({type:'pkcs8',format:'der'}).toString('base64'),
LICENSE_KEY_PEPPER:'test',TELEGRAM_ADMIN_ID:'1',TELEGRAM_CHAT_ID:'2',TELEGRAM_BOT_TOKEN:'test',
TELEGRAM_WEBHOOK_SECRET:'test',TRIAL_DAYS:'7',ACTIVATION_TIMEOUT_SECONDS:'60'};
const messages=[];
let offline=false;
global.fetch=async(url,opts)=>{
  if(offline) throw Error();
  const msg=JSON.parse(opts.body);
  if(url.endsWith('/sendMessage')) messages.push({...msg,message_id:messages.length+1,chat:{id:2}});
  return Response.json({ok:true,result:{message_id:messages.length}});
};
async function post(path,data,status=200,auth='test'){
  const res=await worker.fetch(new Request('https://test/'+path,{method:'POST',
    headers:{'content-type':'application/json','X-Telegram-Bot-Api-Secret-Token':auth},
    body:JSON.stringify(data)}),env);
  const out=await res.json();
  assert.equal(res.status,status,JSON.stringify(out));return out;
}
const issue=async id=>{
  await post('telegram',{message:{text:'/new',chat:{id:2},from:{id:1},message_id:id}});
  return messages.at(-1).text.split('\n')[1];
};
const act=(deviceId,code,status)=>post('v1/activate',{deviceId,code},status);
const poll=(r,deviceId,status)=>post('v1/status',{...r,deviceId},status);
const click=(message,r,action='yes',actor=1)=>post('telegram',{
  callback_query:{id:'123',message,from:{id:actor},data:action+':'+r.id}});
const valid=c=>verify(null,Buffer.from(c.payload),publicKey,Buffer.from(c.signature,'base64'));
const a='a'.repeat(64),b='b'.repeat(64);
await post('telegram',{},403,'bad');
const ka=await issue(1);await issue(1);assert.equal(messages.length,1);
const kb=await issue(2);
const [ra,rb]=await Promise.all([act(a,ka),act(b,kb)]);
const msg=r=>messages.find(m=>m.text.includes(r.id));
await click(msg(ra),ra,'yes',3);
await click(msg(rb),ra);
assert.equal((await poll(ra,a)).status,'pending');
await poll(ra,b,404);
await poll({...ra,secret:rb.secret},a,404);
await poll({...ra,challenge:rb.challenge},a,404);
await click(msg(ra),ra);
assert.equal((await poll(rb,b)).status,'pending');
await click(msg(rb),rb,'no');
assert.equal((await poll(rb,b)).status,'rejected');
await click(msg(ra),ra,'no');
const cert=await poll(ra,a);
assert(valid(cert));assert.equal(JSON.parse(cert.payload).deviceId,a);
assert(!valid({...cert,payload:cert.payload+' '}));
await act(b,ka,409);
now+=11;
const race=await Promise.allSettled([act(a,kb),act(b,kb)]);
assert.equal(race.filter(x=>x.status==='fulfilled').length,1);
const winner=race.find(x=>x.status==='fulfilled').value;
now+=60;
await click(msg(winner),winner);
assert.equal((await poll(winner,race[0].value?a:b)).status,'expired');
offline=true;await act(b,kb,503);offline=false;now+=11;
const r=await act(b,kb);
db.exec("CREATE TRIGGER abort_cert BEFORE INSERT ON license_certificates BEGIN SELECT RAISE(ABORT,'test rollback'); END");
const log=console.error;console.error=()=>{};
await assert.rejects(click(msg(r),r),/service_unavailable/);
console.error=log;
assert.equal((await poll(r,b)).status,'pending');
db.exec('DROP TRIGGER abort_cert');
await Promise.all([click(msg(r),r),click(msg(r),r)]);
assert(valid(await poll(r,b)));
assert.equal(db.prepare("SELECT count(*) AS n FROM audit_logs WHERE event='approved'").get().n,2);
const trial=()=>post('v1/trial',{deviceId:a,nonce:b});
const t=await trial();assert(valid(t));now+=604799;
assert.equal(JSON.parse((await trial()).payload).expiresAt,now+1);
now++;await post('v1/trial',{deviceId:a,nonce:b},403);
const health = config => worker.fetch(new Request('https://test/health'), config);
assert.deepEqual(await (await health(env)).json(),{service:'FinAxis',version:1});
for (const field of Object.keys(env)) {
  const response = await health({...env,[field]:undefined});
  assert.equal(response.status,503);
  assert.deepEqual(await response.json(),{error:'configuration'});
}
const before = messages.length;
const check = (admin,chat) => post('telegram',{message:{
  text:'/check',chat:{id:chat},from:{id:admin},message_id:100
}});
await check(9,2);
await check(1,5);
assert.equal(messages.length,before);
await check(1,2);
assert.equal(messages.length,before+1);
assert.match(messages.at(-1).text,/نجح اختبار التوقيع/);
console.log('PASS: health, missing configuration, private admin check');
console.log('PASS: admin, replay, request isolation, signatures, contention, expiry, failure recovery, rollback, trial');
