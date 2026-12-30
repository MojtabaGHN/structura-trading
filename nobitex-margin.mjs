import {readFileSync,createReadStream} from 'node:fs';
import {createInterface} from 'node:readline/promises';
import {randomUUID} from 'node:crypto';
import {checkedPair,signedHeaders} from './nobitex-auth.mjs';

const scale = 10000000000n;
function units(s) {
    if (typeof s !== 'string' || !/^\d{1,15}(\.\d{1,10})?$/.test(s)) throw Error('Invalid decimal');
    const [a,b=''] = s.split('.');
    return BigInt(a)*scale + BigInt(b.padEnd(10,'0'));
}
const decimal = n => (n/scale + '.' + String(n%scale).padStart(10,'0')).replace(/\.?0+$/,'');
export function plan({coin,type,budget,price,tp,sl,limit},options,market,limits,book) {
    const symbol = coin+'USDT';
    if (!/^[A-Z0-9_]{1,20}$/.test(coin) || !['buy','sell'].includes(type) ||
        market?.[type+'Enabled'] !== true || market.srcCurrency !== coin.toLowerCase() ||
        market.dstCurrency !== 'usdt') throw Error('Unavailable market or side');
    const step = units(options.amountPrecisions[symbol]), tick = units(options.pricePrecisions[symbol]);
    const [p,t,s,l,c] = [price,tp,sl,limit,budget].map(units);
    if (!step || !tick || !c || c>10n*scale || [p,t,s,l].some(v=>!v || v%tick))
        throw Error('Check price tick or budget (max 10 USDT)');
    if (!(type==='buy' ? l<s && s<p && p<t : t<p && p<s && s<l)) throw Error('Invalid exit order');
    const amount = c*scale/p/step*step;
    const value = amount*p;
    if (!amount || value < units(options.minOrders.usdt)*scale || value > 10n*scale*scale)
        throw Error('Outside order limits');
    const capacity = units(limits[type].find(row=>Number(row.leverage)===1)?.limit);
    if (type==='buy' ? value>capacity*scale : amount>capacity) throw Error('Insufficient 1x capacity');
    const bid=units(book.bids[0]?.[0]), ask=units(book.asks[0]?.[0]);
    if (!bid || ask<bid || (ask-bid)*20000n>15n*(ask+bid)) throw Error('Invalid book or spread above 0.15%');
    if (p<bid || p>ask) throw Error('Entry must be within current bid/ask');
    return {type,execution:'limit',srcCurrency:market.srcCurrency,dstCurrency:'usdt',amount:decimal(amount),
        price,leverage:'1',exitOrders:[{price:tp,stopPrice:sl,stopLimitPrice:limit}]};
}

async function manual() {
    const pair = checkedPair(...readFileSync(0,'utf8').trim().split(/\r?\n/).map(x=>x.trim()));
    const tty = createReadStream('/dev/tty');
    const ui = createInterface({input:tty,output:process.stdout,terminal:false});
    const ask = async label => (await ui.question(label+' > ')).trim();
    const host='https://apiv2.nobitex.ir';
    async function get(path,auth=false) {
        const r=await fetch(host+path,{headers:auth?signedHeaders(pair,path):{},redirect:'error',signal:AbortSignal.timeout(9000)});
        const data=await r.json();
        if (!r.ok || data.status!=='ok') throw Error('Read failed');
        return data;
    }
    try {
        const coin=(await ask('Coin e.g. BTC')).toUpperCase();
        if (!/^[A-Z0-9_]{1,20}$/.test(coin)) return;
        const symbol=coin+'USDT';
        const options=(await get('/v2/options')).nobitex;
        const quote=()=>get('/v3/orderbook/'+symbol);
        const book=await quote();
        console.log('Bid',book.bids[0][0],'Ask',book.asks[0][0],'Price tick',options.pricePrecisions[symbol]);
        const fields={coin};
        for (const [k,label] of Object.entries({type:'buy or sell',budget:'Budget USDT (max 10)',price:'Limit entry',tp:'Take profit',sl:'Stop trigger',limit:'Stop limit (below trigger for buy, above for sell)'}))
            fields[k]=await ask(label);
        const check=async()=>plan(fields,options,(await get('/margin/markets/list',true)).markets[symbol],
            (await get('/margin/v2/delegation-limit?market='+symbol,true)).limits,await quote());
        const order=await check();
        order.clientOrderId='S-'+randomUUID().replaceAll('-','').slice(0,24);
        console.log('LIVE',symbol,order,'Entry USDT before fees:',Number(order.amount)*Number(order.price));
        console.log('Exits activate after full fill or cancellation of unfilled remainder. Stop limit may not fill.');
        const confirmation='LIVE '+symbol+' '+order.type+' '+order.clientOrderId.slice(-4);
        const until=Date.now()+60000;
        if (await ask('Type '+confirmation+' to submit once')!==confirmation || Date.now()>until) return;
        const fresh=await check();
        if (Date.now()>until || fresh.amount!==order.amount) return;
        const path='/margin/orders/add',body=JSON.stringify(order);
        const headers={...signedHeaders(pair,path,'POST',body),'Content-Type':'application/json'};
        try {
            const response=await fetch(host+path,{method:'POST',headers,body,redirect:'error',signal:AbortSignal.timeout(10000)});
            const result=await response.json();
            if (response.ok && result.status==='ok' && result.order?.id)
                console.log('Accepted. Verify fill and both exits in Nobitex:',result.order.id);
            else console.log('Unconfirmed. Check orders and exits before any retry.',response.status);
        } catch { console.log('Unknown status. Check Nobitex orders before any retry.'); }
    } finally {ui.close();tty.destroy();}
}
if (process.argv[2]==='--manual') manual().catch(e=>{
    console.error(e.stack?.split('\n')[1]?.includes('at plan ') ? e.message : 'Stopped before submission. Check inputs and access.');
    process.exitCode=1;
});
