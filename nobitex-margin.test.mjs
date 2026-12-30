import test from 'node:test';
import assert from 'node:assert/strict';
import {plan} from './nobitex-margin.mjs';
const fields={coin:'BTC',type:'buy',budget:'10',price:'48700',tp:'49000',sl:'48000',limit:'47900'};
const options={amountPrecisions:{BTCUSDT:'0.000001'},pricePrecisions:{BTCUSDT:'0.01'},minOrders:{usdt:'0.5'}};
const market={srcCurrency:'btc',dstCurrency:'usdt',buyEnabled:true,sellEnabled:true};
const cap=[{leverage:'1',limit:'50'}];
const make=(changes={},ask='48701')=>plan({...fields,...changes},options,market,{buy:cap,sell:cap},{bids:[['48699']],asks:[[ask]]});
test('round down and attach both exits',()=>{
 const o=make();assert.equal(o.amount,'0.000205');assert.equal(o.leverage,'1');
 assert.deepEqual(o.exitOrders,[{price:'49000',stopPrice:'48000',stopLimitPrice:'47900'}]);
});
test('short',()=>assert.equal(make({type:'sell',tp:'48000',sl:'49000',limit:'49100'}).type,'sell'));
test('fail closed',()=>{
 for(const bad of [{budget:'10.000000001'},{budget:'0.1'},{sl:'49000'},{price:'48700.001'},{limit:''},{type:'sell'},{type:'spot'}])
    assert.throws(()=>make(bad));
 assert.throws(()=>make({},'49000'));
});
