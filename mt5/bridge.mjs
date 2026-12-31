import http from 'node:http'
import os from 'node:os'
import fs from 'node:fs'
import path from 'node:path'
import { randomBytes, createCipheriv, createDecipheriv } from 'node:crypto'
import { fileURLToPath } from 'node:url'

export function protect(key, data) {
    const iv = randomBytes(12)
    const cipher = createCipheriv('aes-256-gcm', key, iv)
    return Buffer.concat([iv, cipher.update(JSON.stringify(data)), cipher.final(), cipher.getAuthTag()])
}

export function open(key, bytes) {
    const cipher = createDecipheriv('aes-256-gcm', key, bytes.subarray(0, 12))
    cipher.setAuthTag(bytes.subarray(-16))
    return JSON.parse(Buffer.concat([cipher.update(bytes.subarray(12, -16)), cipher.final()]))
}

export function isAllowedDemoServer(server, expectedServer = '') {
    if (typeof server !== 'string' || !server) return false
    const s = server.trim().toLowerCase()
    const expected = typeof expectedServer === 'string' ? expectedServer.trim().toLowerCase() : ''
    if (expected) return s === expected
    if (s === 'wmmarkets-demo') return true
    return s.includes('vittaverse') && s.includes('demo')
}

function formatPrice(value) {
    if (!Number.isFinite(value)) return '0'
    const abs = Math.abs(value)
    const decimals = abs >= 1000 ? 2 : abs >= 1 ? 4 : 6
    return value.toFixed(decimals).replace(/\.?0+$/, '')
}

export function bridge(file, login, now = Date.now, expectedServer = '', onEntry = null) {
    if (!Number.isSafeInteger(login) || login <= 0) throw Error('Demo account required')
    let state, seen = 0
    const records = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file)) : []
    const save = () => {
        fs.writeFileSync(file + '.tmp', JSON.stringify(records), {mode: 0o600})
        fs.renameSync(file + '.tmp', file)
    }
    // A crash after dispatch must never cause the same order to be sent again.
    for (const r of records) {
        if (r.status === 'sent') r.status = 'unknown'
        if (r.status === 'queued') r.status = 'expired'
    }
    const pending = () => records.find(r => r.status === 'queued' || r.status === 'sent')
    function expire() {
        const r = pending()
        if (r && now() > r.expires) {
            r.status = r.status === 'queued' ? 'expired' : 'unknown'
            save()
        }
    }
    function poll(data) {
        if (!isAllowedDemoServer(data.server, expectedServer) || data.login !== login ||
            data.currency !== 'USD' || !Array.isArray(data.positions) ||
            !Array.isArray(data.deals) || !Array.isArray(data.quotes)) throw Error('account')
        state = data
        seen = now()
        expire()
        let changed = false
        const columns = Object.groupBy(data.deals, d => d.id)
        for (const r of records) {
            if (data.ack?.id === r.id && ['sent','unknown'].includes(r.status)) {
                if (['filled','rejected','unknown'].includes(data.ack.status)) {
                    Object.assign(r, {status:data.ack.status, code:data.ack.code, ticket:data.ack.ticket})
                    changed = true
                }
            }
            if (r.broker && r.broker.toLowerCase() !== data.server.toLowerCase()) continue
            const history = columns[r.id]
            if (!history?.some(d => d.entry)) continue
            const entries = history.filter(d => d.entry)
            const qty = entries.reduce((v,d) => v+d.lots,0)
            const exits = history.filter(d => !d.entry)
            const closed = exits.reduce((v,d) => v+d.lots,0)
            const result = {broker:data.server,status:closed+1e-8 >= qty ? 'closed' : 'filled', lots:qty,
                price:entries.reduce((v,d) => v+d.price*d.lots,0)/qty,
                pnl:history.reduce((v,d) => v+d.pnl,0), ticket:entries[0].ticket}
            const first = entries[0], last = exits.at(-1)
            if (first.positionID) {
                const total = name => history.reduce((sum,d) => sum+(d[name] ?? 0),0)
                Object.assign(result,{positionID:first.positionID, openedAt:first.at, contract:first.contract,
                    closedLots:closed, gross:total('gross'), commission:total('commission'),
                    swap:total('swap'), fee:total('fee')})
                if (closed>0) result.exitPrice=exits.reduce((sum,d)=>sum+d.price*d.lots,0)/closed
                if (result.status==='closed' && last) {
                    result.closedAt=last.at
                    result.exitTicket=last.ticket
                    result.exitReason=last.reason
                    if (r.status !== 'closed' && !r.telegramState) result.telegramState='pending'
                }
            }
            if (onEntry && !r.entryReported && result.status==='filled' && result.openedAt && result.openedAt >= now()-86400000) {
                try {
                    onEntry('mt5.'+login+'.'+r.id+'.filled',[
                        'دمو • '+data.server+' • '+r.symbol+' • باز شد',
                        (r.buy?'خرید':'فروش')+' • '+qty+' لات • ورود '+formatPrice(result.price),
                        'TP '+formatPrice(r.tp)+' • SL '+formatPrice(r.sl)
                    ].join('\n'))
                    result.entryReported=true
                } catch { /* The next poll retries without blocking the trading journal. */ }
            }
            if (Object.entries(result).some(([k,v]) => r[k] !== v)) {
                Object.assign(r,result)
                changed = true
            }
        }
        if (changed) save()
        const r = pending()
        if (!r || r.status !== 'queued' || !data.enabled) return '-'
        r.status = 'sent'
        save()
        return [r.id,r.symbol,r.buy ? 'B':'S',r.sl,r.tp,r.risk,r.priceCap,Math.floor(r.expires/1000)].join('|')
    }
    function phone(request) {
        expire()
        const online = !!state && now()-seen < 5500
        const response = {requestID:request.requestID,online,records:records.slice(-300).reverse(),
            snapshot:online ? state : null}
        if (request.kind === 'status') return response
        const {signal,symbol,buy,risk,sl,tp,priceCap} = request
        if (request.kind !== 'order' || typeof signal !== 'string' || !signal || signal.length > 512 ||
            typeof symbol !== 'string' || !/^[A-Za-z0-9._@-]{3,24}$/.test(symbol) || typeof buy !== 'boolean' ||
            ![sl,tp,risk,priceCap].every(x => Number.isFinite(x) && x>0) || risk>50) throw Error('invalid')
        if (records.some(r => r.signal === signal && !['expired','rejected'].includes(r.status))) throw Error('duplicate')
        if (records.some(r => r.requestID === request.requestID)) throw Error('duplicate')
        if (!online || !state.enabled) throw Error('offline')
        if (pending() || state.positions.some(p => p.symbol===symbol) ||
            records.some(r=>r.symbol===symbol && ['unknown','filled'].includes(r.status))) throw Error('busy')
        const q = state.quotes.find(q => q.symbol===symbol)
        if (!q || !(q.bid>0 && q.ask>=q.bid) || (q.ask-q.bid)*200/(q.ask+q.bid)>0.15 ||
            (buy ? !(sl<q.bid && q.ask<=priceCap && priceCap<tp) : !(sl>q.ask && q.bid>=priceCap && priceCap>tp)) ||
            Math.abs(priceCap/(buy?q.ask:q.bid)-1)>0.001) throw Error('price')
        const created = now()
        records.push({broker:state.server,id:randomBytes(8).toString('hex'),signal,requestID:request.requestID,
            created,expires:created+12000,symbol,buy,sl,tp,risk,priceCap,status:'queued'})
        save()
        return phone({...request,kind:'status'})
    }
    let sending=false
    async function deliver(send) {
        if (sending) return
        const r=records.find(item=>item.status==='closed' && item.telegramState==='pending' && (item.retryAt??0)<=now())
        if (!r) return
        sending=true
        try {
            await send(r)
            r.telegramState='sent'
            delete r.retryAt
        } catch {
            r.retryAt=now()+60000
        } finally {
            sending=false
            save()
        }
    }
    return {phone,poll,deliver}
}

// Persist only authenticated app reports. Keep a bounded receipt history across restarts.
export function reportQueue(file,key,now=Date.now) {
    let entries=fs.existsSync(file) ? open(key,fs.readFileSync(file)) : []
    let busy=false
    function commit(next) {
        fs.writeFileSync(file+'.tmp',protect(key,next),{mode:0o600})
        fs.renameSync(file+'.tmp',file)
        entries=next
    }
    function add(id,text) {
        if (typeof id!=='string' || !/^[a-zA-Z0-9:._-]{1,150}$/.test(id) ||
            typeof text!=='string' || !text.trim() || text.length>3000) throw Error('invalid')
        if (entries.some(e=>e.id===id)) return
        const pending=entries.filter(e=>e.text)
        if (pending.length>=250) throw Error('busy')
        commit([...entries.filter(e=>!e.text).slice(-500),...pending,{id,text}])
    }
    async function deliver(send) {
        if (busy) return
        const event=entries.find(e=>e.text && (e.retry??0)<=now())
        if (!event) return
        busy=true
        try {
            let replacement={id:event.id}
            try { await send(event.text) } catch { replacement={...event,retry:now()+60000} }
            commit(entries.map(e=>e.id===event.id?replacement:e))
        } finally { busy=false }
    }
    return {add,deliver}
}

export function start(dir, host) {
    const key = Buffer.from(fs.readFileSync(path.join(dir,'key'),'utf8').trim(),'base64')
    const token = fs.readFileSync(path.join(dir,'ea'),'utf8').trim()
    if (key.length !== 32 || token.length < 32) throw Error('Missing pairing credentials')
    const login = Number(fs.readFileSync(path.join(dir,'login'),'utf8'))
    const serverFile = path.join(dir,'server')
    const expectedServer = fs.existsSync(serverFile) ? fs.readFileSync(serverFile,'utf8').trim() : ''
    const configFile=path.join(dir,'telegram-'+login+'.bin')
    let telegram=fs.existsSync(configFile) ? open(key,fs.readFileSync(configFile)) : null
    const reportPath=path.join(dir,'venue-alerts-'+login+'.bin')
    const queue=reportQueue(reportPath,key)
    const service = bridge(path.join(dir,'journal-'+login+'.json'),login,Date.now,expectedServer,queue.add)
    async function sendText(text) {
        const res=await fetch('https://api.telegram.org/bot'+telegram.token+'/sendMessage',{
            method:'POST',headers:{'Content-Type':'application/json'},redirect:'error',
            body:JSON.stringify({chat_id:telegram.chat,text}),signal:AbortSignal.timeout(10000)})
        if (!res.ok || !(await res.json()).ok) throw Error('delivery')
    }
    setInterval(()=>{
        if (telegram) queue.deliver(sendText).catch(()=>console.error('Report queue failed'))
    },5000).unref()
    setInterval(()=>{
        if (!telegram) return
        service.deliver(async r=>{
            const label=({target:'✅ حد سود',stop:'🛑 حد ضرر',manual:'خروج دستی',stopout:'خروج اجباری'})[r.exitReason] ?? 'بسته شد'
            const text=[label+' • دموی MT5 • '+(r.broker || expectedServer || 'کارگزار نامشخص'),r.symbol+' • '+(r.buy?'خرید':'فروش')+' • '+r.lots+' لات',
                'ورود '+formatPrice(r.price)+' • خروج '+formatPrice(r.exitPrice),
                'TP '+formatPrice(r.tp)+' • SL '+formatPrice(r.sl),
                'سود و زیان خالص '+r.pnl.toFixed(2)+' دلار','شماره خروج '+r.exitTicket].join('\n')
            await sendText(text)
        }).catch(()=>console.error('Demo alert persistence failed'))
    },3000).unref()
    function listen(address, port, agent) {
        const server = http.createServer(async (req,res) => {
            res.setHeader('Cache-Control','no-store')
            try {
                if (req.method!=='POST' || req.url!=='/demo' ||
                    (agent && req.headers.authorization!=='Bearer '+token)) throw Error()
                const chunks=[]
                let length=0
                for await (const chunk of req) {
                    length+=chunk.length
                    if (length>(agent?2000000:8192)) throw Error()
                    chunks.push(chunk)
                }
                const body=Buffer.concat(chunks)
                if (agent) return res.end(service.poll(JSON.parse(body)))
                const request=open(key,body)
                if (typeof request.requestID!=='string' || !Number.isFinite(request.time) ||
                    Math.abs(Date.now()-request.time)>15000) throw Error()
                let response
                try {
                    if (request.kind==='venueReport') {
                        if (!telegram) throw Error('unconfigured')
                        queue.add(request.reportID,request.report)
                        request.kind='status'
                    }
                    if (request.kind==='telegram') {
                        const {token,chat}=request
                        if (typeof token!=='string' || typeof chat!=='string' ||
                            !/^\d{5,16}:[\w-]{25,100}$/.test(token) || !/^-?\d{1,20}$/.test(chat)) throw Error('telegram')
                        fs.writeFileSync(configFile+'.tmp',protect(key,{token,chat}),{mode:0o600})
                        fs.renameSync(configFile+'.tmp',configFile)
                        telegram={token,chat}
                        request.kind='status'
                    }
                    response=service.phone(request)
                    response.telegramConfigured=!!telegram
                }
                catch (e) { response={requestID:request.requestID,error:e.message} }
                res.end(protect(key,response))
            } catch { res.writeHead(400).end() }
        })
        server.requestTimeout=8000
        server.listen(port,address)
        return server
    }
    return [listen('127.0.0.1',18765,true),listen(host,18766,false)]
}

if (process.argv[1]===fileURLToPath(import.meta.url)) {
    const host=Object.entries(os.networkInterfaces()).filter(([name])=>/^en\d+$/.test(name))
        .flatMap(([,items])=>items).find(i=>i.family==='IPv4' && /^(192\.168\.|10\.|172\.(1[6-9]|2\d|3[01])\.)/.test(i.address))
    if (!host) throw Error('No local network')
    start(path.dirname(process.argv[1]),host.address)
}
