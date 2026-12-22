// FinAxis. Cloudflare module Worker, D1 binding DB, migration 0001.
const bytes = s => new TextEncoder().encode(s);
const b64 = data => btoa(String.fromCharCode(...new Uint8Array(data)));
const token = () => b64(crypto.getRandomValues(new Uint8Array(32)))
  .replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
const json = (body, status = 200) => Response.json(body, {
  status, headers: {'Cache-Control':'no-store'}
});
const fail = (error, status = 400) => json({error}, status);
const sql = (e, query, ...args) => e.DB.prepare(query).bind(...args);
const digest = async s => b64(await crypto.subtle.digest('SHA-256', bytes(s)));
const isDevice = s => typeof s === 'string' && /^[a-f0-9]{64}$/.test(s);

async function keyDigest(e, code) {
  const key = await crypto.subtle.importKey('raw', bytes(e.LICENSE_KEY_PEPPER),
    {name:'HMAC', hash:'SHA-256'}, false, ['sign']);
  return b64(await crypto.subtle.sign('HMAC', key, bytes(code)));
}

async function sign(e, fields) {
  const key = await crypto.subtle.importKey('pkcs8',
    Uint8Array.from(atob(e.LICENSE_PRIVATE_KEY), c => c.charCodeAt(0)),
    'Ed25519', false, ['sign']);
  const payload = JSON.stringify({product:'FinAxis', version:1, ...fields});
  return {payload, signature:b64(await crypto.subtle.sign('Ed25519', key, bytes(payload)))};
}

async function telegram(e, method, body) {
  const res = await fetch('https://api.telegram.org/bot'+e.TELEGRAM_BOT_TOKEN+'/'+method, {
    method:'POST', headers:{'Content-Type':'application/json'},
    body:JSON.stringify(body), signal:AbortSignal.timeout(7000), redirect:'error'
  });
  const data = await res.json();
  if (!res.ok || !data.ok) throw Error('telegram');
  return data.result;
}

function device(e,id) {
  return sql(e,`INSERT INTO devices VALUES (?,unixepoch(),unixepoch())
    ON CONFLICT(id) DO UPDATE SET last_seen=unixepoch()`,id);
}

function logChange(e,event,request,license,actor) {
  return sql(e,`INSERT INTO audit_logs(event,request_id,license_id,actor,created_at)
    SELECT ?,?,?,?,unixepoch() WHERE changes()=1`,event,request,license,actor);
}

async function trial(e,{deviceId,nonce}) {
  if (!isDevice(deviceId) || !isDevice(nonce)) return fail('invalid');
  const [, , , result] = await e.DB.batch([
    device(e,deviceId),
    sql(e,`INSERT INTO trials VALUES (?,unixepoch(),unixepoch()+604800)
      ON CONFLICT(device_id) DO NOTHING`,deviceId),
    logChange(e,'trial_started',null,null,deviceId),
    sql(e,'SELECT *,unixepoch() AS now FROM trials WHERE device_id=?',deviceId)
  ]);
  const row = result.results[0];
  if (row.now >= row.expires_at) return fail('trial_expired',403);
  return json(await sign(e,{kind:'trial',deviceId,nonce,now:row.now,expiresAt:row.expires_at}));
}

// The Telegram message ID makes repeated delivery of /new idempotent.
async function issue(e,m) {
  const id = 'tg-'+m.chat.id+'-'+m.message_id;
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const code = Array.from(crypto.getRandomValues(new Uint8Array(20)),
    n => alphabet[n%32]).join('').match(/..../g).join('-');
  const [insert] = await e.DB.batch([
    sql(e,`INSERT INTO licenses(id,key_digest,key_hint,created_at)
      VALUES (?,?,?,unixepoch()) ON CONFLICT(id) DO NOTHING`,id,await keyDigest(e,code),code.slice(-4)),
    logChange(e,'issued',null,id,String(m.from.id))
  ]);
  if (!insert.meta.changes) return;
  try {
    await telegram(e,'sendMessage',{chat_id:m.chat.id,text:'FinAxis — رمز لجهاز واحد\n'+code});
  } catch {
    await e.DB.batch([
      sql(e,'UPDATE licenses SET blocked=1 WHERE id=? AND device_id IS NULL',id),
      logChange(e,'delivery_uncertain_blocked',null,id,'server')
    ]);
    throw Error('delivery');
  }
}

function expire(e,license) {
  return sql(e,`UPDATE activation_requests SET status='expired',decided_at=unixepoch(),
    decided_by='server' WHERE license_id=? AND status='pending' AND expires_at<=unixepoch()`,license);
}

async function start(e,{deviceId,code}) {
  if (!isDevice(deviceId) || typeof code !== 'string' ||
      !/^(?:[A-Z0-9]{4}-){4}[A-Z0-9]{4}$/.test(code)) return fail('invalid');
  const license = await sql(e,`SELECT id FROM licenses WHERE key_digest=?
    AND blocked=0 AND device_id IS NULL`,await keyDigest(e,code)).first();
  if (!license) return fail('unavailable',409);
  const id=crypto.randomUUID(), challenge=token(), secret=token();
  const [,,,insert] = await e.DB.batch([
    device(e,deviceId), expire(e,license.id),
    logChange(e,'expired',null,license.id,'server'),
    sql(e,`INSERT INTO activation_requests
      (id,license_id,device_id,challenge,poll_secret_digest,created_at,expires_at)
      SELECT ?,id,?,?,?,unixepoch(),unixepoch()+60 FROM licenses
      WHERE id=? AND blocked=0 AND device_id IS NULL
      AND NOT EXISTS (SELECT 1 FROM activation_requests WHERE license_id=?
        AND created_at>unixepoch()-10)
      ON CONFLICT DO NOTHING RETURNING expires_at`,id,deviceId,challenge,await digest(secret),license.id,license.id),
    logChange(e,'requested',id,license.id,deviceId)
  ]);
  if (!insert.results.length) return fail('unavailable',409);
  try {
    const sent = await telegram(e,'sendMessage',{
      chat_id:e.TELEGRAM_CHAT_ID,protect_content:true,
      text:['FinAxis — طلب تفعيل',code,'الجهاز '+deviceId,'الطلب '+id,'المهلة 60 ثانية'].join('\n'),
      reply_markup:{inline_keyboard:[[
        {text:'قبول',callback_data:'yes:'+id},{text:'رفض',callback_data:'no:'+id}
      ]]}
    });
    await sql(e,'UPDATE activation_requests SET telegram_message_id=? WHERE id=?',
      String(sent.message_id),id).run();
  } catch {
    await e.DB.batch([
      sql(e,`UPDATE activation_requests SET status='rejected',decided_at=unixepoch(),
        decided_by='server' WHERE id=? AND status='pending'`,id),
      logChange(e,'notification_failure',id,license.id,'server')
    ]);
    return fail('notification_failure',503);
  }
  return json({id,challenge,secret,expiresAt:insert.results[0].expires_at});
}

async function poll(e,{id,challenge,secret,deviceId}) {
  if (!isDevice(deviceId) || ![id,challenge,secret].every(x=>typeof x==='string' && x.length<=64))
    return fail('invalid');
  const row = await sql(e,`SELECT r.status,r.expires_at,r.license_id,unixepoch() AS now,
    c.payload,c.signature FROM activation_requests r LEFT JOIN license_certificates c
    ON c.request_id=r.id AND c.device_id=r.device_id AND c.license_id=r.license_id
    WHERE r.id=? AND r.challenge=? AND r.poll_secret_digest=? AND r.device_id=?`,
    id,challenge,await digest(secret),deviceId).first();
  if (!row) return fail('unknown',404);
  if (row.status==='pending' && row.now>=row.expires_at) {
    await e.DB.batch([expire(e,row.license_id),logChange(e,'expired',id,row.license_id,'server')]);
    return json({status:'expired'});
  }
  return json(row.status==='approved' ? {status:row.status,payload:row.payload,signature:row.signature}
    : {status:row.status});
}

async function decide(e,q) {
  const match = /^(yes|no):([a-f0-9-]{36})$/.exec(q.data);
  if (!match) return 'طلب غير صالح';
  const [,action,id]=match, actor=String(q.from.id), message=String(q.message.message_id);
  const row=await sql(e,`SELECT *,unixepoch() AS now FROM activation_requests
    WHERE id=? AND telegram_message_id=?`,id,message).first();
  if (!row || row.status!=='pending') return 'الطلب غير متاح أو سبق حسمه';
  const license=row.license_id, approve=action==='yes';
  const status=approve?'approved':'rejected';
  const batch=[
    expire(e,license),logChange(e,'expired',id,license,'server'),
    sql(e,`UPDATE activation_requests SET status=?,decided_by=?,decided_at=unixepoch()
      WHERE id=? AND status='pending' AND expires_at>unixepoch() AND telegram_message_id=?
      AND EXISTS (SELECT 1 FROM licenses WHERE id=? AND blocked=0 AND device_id IS NULL)
      RETURNING id`,status,actor,id,message,license),
    logChange(e,status,id,license,actor)
  ];
  if (approve) {
    const cert=await sign(e,{kind:'lifetime',deviceId:row.device_id,licenseId:license,
      requestId:id,challenge:row.challenge,issuedAt:row.now});
    batch.push(
      sql(e,`UPDATE licenses SET device_id=?,activated_at=unixepoch()
        WHERE id=? AND device_id IS NULL AND blocked=0 AND EXISTS
        (SELECT 1 FROM activation_requests WHERE id=? AND status='approved')`,row.device_id,license,id),
      sql(e,`INSERT INTO license_certificates
        SELECT license_id,id,device_id,?,?,? FROM activation_requests
        WHERE id=? AND status='approved' ON CONFLICT(request_id) DO NOTHING`,
        cert.payload,cert.signature,row.now,id)
    );
  }
  const result=await e.DB.batch(batch);
  return result[2].results.length ? (approve?'تم التفعيل':'تم الرفض') : 'انتهت المهلة أو سبق حسم الطلب';
}

async function webhook(e,u) {
  const q=u.callback_query, m=q?.message ?? u.message;
  if (String(m?.chat?.id)!==String(e.TELEGRAM_CHAT_ID) ||
      String((q??m)?.from?.id)!==String(e.TELEGRAM_ADMIN_ID)) return json({ok:true});
  if (q) {
    const text=await decide(e,q);
    await telegram(e,'answerCallbackQuery',{callback_query_id:q.id,text}).catch(()=>{});
    if (text==='تم التفعيل' || text==='تم الرفض') {
      await telegram(e,'editMessageText',{chat_id:m.chat.id,message_id:m.message_id,
        text:m.text+'\n'+text,reply_markup:{inline_keyboard:[]}}).catch(()=>{});
    }
  } else if (m.text==='/new') await issue(e,m);
  else if (m.text==='/check') {
    await sign(e,{kind:'test'});
    await e.DB.prepare('SELECT id FROM licenses LIMIT 1').first();
    await telegram(e,'sendMessage',{chat_id:m.chat.id,text:'FinAxis — نجح اختبار التوقيع والاتصال بقاعدة البيانات'});
  }
  return json({ok:true});
}

export default {
  async fetch(req,e) {
    try {
      const path=new URL(req.url).pathname;
      if (!e.DB || !['LICENSE_PRIVATE_KEY','LICENSE_KEY_PEPPER','TELEGRAM_ADMIN_ID',
        'TELEGRAM_CHAT_ID','TELEGRAM_WEBHOOK_SECRET','TELEGRAM_BOT_TOKEN'].every(k=>e[k])
        || Number(e.TRIAL_DAYS)!==7 || Number(e.ACTIVATION_TIMEOUT_SECONDS)!==60)
        return fail('configuration',503);
      if (path==='/health' && req.method==='GET') return json({service:'FinAxis',version:1});
      if (req.method!=='POST') return fail('not_found',404);
      if (path==='/telegram' &&
        req.headers.get('X-Telegram-Bot-Api-Secret-Token')!==e.TELEGRAM_WEBHOOK_SECRET)
        return fail('forbidden',403);
      if (!req.headers.get('content-type')?.startsWith('application/json')) return fail('json_required',415);
      const limit=path==='/telegram'?65536:2048;
      if (Number(req.headers.get('content-length'))>limit) return fail('too_large',413);
      const reader=req.body?.getReader();
      if (!reader) return fail('invalid');
      let size=0, body='';
      const decoder=new TextDecoder();
      while (true) {
        const {done,value}=await reader.read();
        if (done) break;
        size+=value.length;
        if (size>limit) { await reader.cancel(); return fail('too_large',413); }
        body+=decoder.decode(value,{stream:true});
      }
      let data;
      try { data=JSON.parse(body+decoder.decode()); } catch { return fail('invalid'); }
      if (!data || typeof data!=='object') return fail('invalid');
      if (path==='/telegram') return await webhook(e,data);
      if (path==='/v1/trial') return await trial(e,data);
      if (path==='/v1/activate') return await start(e,data);
      if (path==='/v1/status') return await poll(e,data);
      return fail('not_found',404);
    } catch { return fail('service_unavailable',503); }
  }
};
