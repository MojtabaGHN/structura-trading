import test from 'node:test'
import assert from 'node:assert/strict'
import {bridge,protect,open,reportQueue} from './bridge.mjs'
import {mkdtempSync,rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {randomBytes} from 'node:crypto'

const snapshot={login:12345678,server:'wmmarkets-demo',currency:'USD',enabled:true,
    quotes:[{symbol:'BTCUSD',bid:48000,ask:48015}],positions:[],deals:[]}
const order={kind:'order',signal:'test',requestID:'uuid',symbol:'BTCUSD',buy:true,priceCap:48039,sl:47800,tp:48400,risk:5}
function setup(t) {
    const dir=mkdtempSync(tmpdir()+'/structura-')
    t.after(()=>rmSync(dir,{recursive:true}))
    let ms=100000
    const create=()=>bridge(dir+'/journal',snapshot.login,()=>ms)
    return {s:create(),create,advance:n=>ms+=n}
}
test('authenticated encryption rejects modified data',()=>{
    const key=randomBytes(32),data=protect(key,order)
    assert.deepEqual(open(key,data),order)
    data[14]^=1
    assert.throws(()=>open(key,data))
})
test('account, risk, spread and position checks',t=>{
    const {s}=setup(t)
    assert.throws(()=>s.poll({...snapshot,server:'WMMarkets-Real1'}))
    assert.throws(()=>s.poll({...snapshot,server:'Vittaverse-Live'}))
    assert.throws(()=>s.poll({...snapshot,login:1}))
    assert.throws(()=>s.phone(order),/offline/)
    s.poll(snapshot)
    for(const bad of [{risk:51},{risk:0},{symbol:'ADAUSD'},{sl:49000},{tp:45000},{priceCap:49000}])
        assert.throws(()=>s.phone({...order,...bad}))
    s.poll({...snapshot,quotes:[{symbol:'BTCUSD',bid:47950,ask:48030}]})
    assert.throws(()=>s.phone(order),/price/)
    s.poll({...snapshot,positions:[{symbol:'BTCUSD'}]})
    assert.throws(()=>s.phone(order),/busy/)
})
test('vittaverse demo server and multi-symbol quotes work dynamically',t=>{
    const {s}=setup(t)
    const vittaSnapshot={...snapshot,server:'vittaverse-demo',
        quotes:[{symbol:'SOLUSD',bid:60.0,ask:60.05},{symbol:'XAUUSD',bid:3580.0,ask:3581.0}]}
    s.poll(vittaSnapshot)
    const solOrder={kind:'order',signal:'sol-1',requestID:'uuid-sol',symbol:'SOLUSD',buy:true,priceCap:60.08,sl:59.2,tp:61.5,risk:5}
    assert.throws(()=>s.phone({...solOrder,requestID:'uuid-2',signal:'doge-1',symbol:'DOGEUSD'}),/price/)
    const res=s.phone(solOrder)
    assert.equal(res.records[0].symbol,'SOLUSD')
    assert.equal(s.poll(vittaSnapshot),res.records[0].id+'|SOLUSD|B|59.2|61.5|5|60.08|112')
})
test('single dispatch, restart recovery, partial close and final net PnL',t=>{
    const {s,create}=setup(t)
    s.poll(snapshot)
    const id=s.phone(order).records[0].id
    assert.throws(()=>s.phone({...order,requestID:'new'}),/duplicate/)
    assert.equal(s.poll(snapshot),id+'|BTCUSD|B|47800|48400|5|48039|112')
    assert.equal(s.poll(snapshot),'-')
    const next=create()
    assert.equal(next.poll(snapshot),'-')
    assert.equal(next.phone({kind:'status'}).records[0].status,'unknown')
    const deals=[{entry:true,id,lots:2,price:48015,pnl:-1,ticket:'1'},{entry:false,id,lots:1,pnl:4}]
    next.poll({...snapshot,deals})
    assert.equal(next.phone({kind:'status'}).records[0].status,'filled')
    next.poll({...snapshot,deals:[...deals,{entry:false,id,lots:1,pnl:3}]})
    const record=next.phone({kind:'status'}).records[0]
    assert.equal(record.status,'closed')
    assert.equal(record.pnl,6)
})
test('stale orders expire and short direction survives encoding',t=>{
    const {s,advance}=setup(t)
    s.poll(snapshot)
    s.phone(order)
    advance(13000)
    assert.equal(s.poll(snapshot),'-')
    assert.throws(()=>s.phone(order),/duplicate/)
    s.phone({...order,buy:false,requestID:'new',priceCap:47976,sl:48200,tp:47000})
    assert.match(s.poll(snapshot),/BTCUSD\|S\|48200\|47000/)
})

test('demo spread accepts 0.15 percent and rejects wider quotes', t => {
    const {s}=setup(t)
    const poll = bid => s.poll({...snapshot,quotes:[{symbol:'BTCUSD',bid,ask:48036}]})
    poll(47963)
    assert.throws(()=>s.phone(order),/price/)
    poll(47964)
    assert.equal(s.phone(order).records[0].status,'queued')
})
test('manual demo keeps a separate journal ID across restart and blocks replay', t => {
    const {s,create}=setup(t)
    const manual={...order,signal:'manual:'+randomBytes(16).toString('hex')}
    s.poll(snapshot)
    const record=s.phone(manual).records[0]
    assert.equal(record.signal,manual.signal)
    assert.ok(s.poll(snapshot).startsWith(record.id+'|BTCUSD|'))
    const restarted=create()
    restarted.poll(snapshot)
    assert.equal(restarted.phone({kind:'status'}).records[0].signal,manual.signal)
    assert.throws(()=>restarted.phone({...manual,requestID:'retry'}),/duplicate/)
})
for (const reason of ['target','stop','manual']) {
    test('demo close report and durable alert: '+reason,async t=>{
        const {s,create,advance}=setup(t)
        s.poll(snapshot)
        const id=s.phone(order).records[0].id
        s.poll(snapshot)
        const deals=[
            {id,entry:true,ticket:'11',positionID:'55',at:100000,price:48015,lots:2,contract:1,commission:-1,pnl:-1},
            {id,entry:false,ticket:'12',at:101000,price:48025,lots:1,reason:'manual',gross:10,pnl:10}
        ]
        let count=0
        const send=async()=>{count++}
        s.poll({...snapshot,deals})
        await s.deliver(send)
        assert.equal(count,0)
        deals.push({id,entry:false,ticket:'13',at:102000,price:47995,lots:1,reason,gross:-20,swap:-2,pnl:-22})
        s.poll({...snapshot,deals})
        const r=s.phone({kind:'status'}).records[0]
        assert.deepEqual([r.exitReason,r.exitPrice,r.pnl,r.exitTicket,r.positionID,r.closedLots],[reason,48010,-13,'13','55',2])
        await s.deliver(async()=>{throw Error('network')})
        const again=create()
        advance(61000)
        again.poll({...snapshot,deals})
        await Promise.all([again.deliver(send),again.deliver(send)])
        const last=create()
        last.poll({...snapshot,deals})
        await last.deliver(send)
        assert.equal(count,1)
    })
}

test('venue reports deduplicate, retry after restart and never enter the trading queue',async t=>{
    const dir=mkdtempSync(tmpdir()+'/venue-')
    t.after(()=>rmSync(dir,{recursive:true,force:true}))
    const key=randomBytes(32)
    let now=0
    const make=()=>reportQueue(dir+'/reports',key,()=>now)
    const q=make()
    assert.throws(()=>q.add('', 'bad'))
    q.add('nob:42:close','closed')
    q.add('nob:42:close','duplicate')
    await q.deliver(async()=>{throw Error('offline')})
    const again=make(), out=[]
    const send=async text=>out.push(text)
    await again.deliver(send)
    assert.equal(out.length,0)
    now=61000
    await Promise.all([again.deliver(send),again.deliver(send)])
    const last=make()
    last.add('nob:42:close','duplicate')
    await last.deliver(send)
    assert.deepEqual(out,['closed'])
})

test('confirmed demo entry reports its broker once and ignores unrelated broker history', t=>{
    const dir=mkdtempSync(tmpdir()+'/entries-')
    t.after(()=>rmSync(dir,{recursive:true,force:true}))
    const sent=[]
    const create=()=>bridge(dir+'/orders',snapshot.login,()=>100000,'',(id,text)=>sent.push({id,text}))
    const b=create()
    b.poll(snapshot)
    const id=b.phone(order).records[0].id
    b.poll(snapshot)
    const filled={...snapshot,deals:[{id,entry:true,ticket:'11',positionID:'55',at:100000,price:48015,lots:2,contract:1,pnl:0}]}
    b.poll(filled)
    create().poll(filled)
    assert.equal(sent.length,1)
    assert.match(sent[0].text,/wmmarkets-demo/)
    assert.match(sent[0].text,/BTCUSD/)
    b.poll({...filled,server:'Vittaverse-Demo'})
    assert.equal(b.phone({kind:'status'}).records[0].broker,snapshot.server)
})
