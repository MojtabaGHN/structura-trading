import test from 'node:test'
import assert from 'node:assert/strict'
import {bridge,protect,open} from './bridge.mjs'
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
    assert.throws(()=>s.poll({...snapshot,login:1}))
    assert.throws(()=>s.phone(order),/offline/)
    s.poll(snapshot)
    for(const bad of [{risk:51},{risk:0},{symbol:'ADAUSD'},{sl:49000},{tp:45000},{priceCap:49000}])
        assert.throws(()=>s.phone({...order,...bad}))
    s.poll({...snapshot,quotes:[{symbol:'BTCUSD',bid:48000,ask:48030}]})
    assert.throws(()=>s.phone(order),/price/)
    s.poll({...snapshot,positions:[{symbol:'BTCUSD'}]})
    assert.throws(()=>s.phone(order),/busy/)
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
