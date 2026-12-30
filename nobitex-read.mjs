import { randomBytes, generateKeyPairSync } from 'node:crypto';
import { checkedPair, signedHeaders } from './nobitex-auth.mjs';
import { readFileSync } from 'node:fs';

const publicOnly = process.argv.includes('--public-check');
const test = process.argv.includes('--self-test');
const fixture = test && generateKeyPairSync('ed25519').privateKey.export({format:'jwk'});
const [inputPublic, secret] = test ? [fixture.x, fixture.d]
    : publicOnly ? [] : readFileSync(0, 'utf8').trim().split(/\r?\n/).map(x => x.trim());
let pair;
const headers = path => signedHeaders(pair, path);
function reason(body) {
    // Never print server-provided strings, which may contain credentials.
    const msg = [body?.detail, body?.code, body?.message, body?.error].join(' ');
    for (const [pattern, hint] of [
        [/timestamp|clock|زمان/i, 'Check automatic date and time'],
        [/\bip\b|ipaddress|ipnotallowed|whitelist|آی.?پی/i, 'Check allowed IP for this network'],
        [/signature|امضا/i, 'Server rejected signature despite local key match'],
        [/inactive|deleted|غیرفعال/i, 'Inactive account or key'],
        [/expired|منقضی/i, 'Check API key expiry'],
        [/permission|مجوز|دسترسی/i, 'Check READ permission'],
        [/api.?key|کلید/i, 'Check public API key and key status']
    ]) if (pattern.test(msg)) return hint;
    return 'No specific reason. Check allowed IP and key pair';
}

async function get(path) {
    if (process.argv.includes('--verbose')) console.log('GET', path);
    const response = await fetch('https://apiv2.nobitex.ir' + path, {
        method: 'GET', headers: publicOnly ? {} : headers(path), redirect: 'error', signal: AbortSignal.timeout(12000)
    });
    const data = await response.json().catch(() => null);
    if (!response.ok || data?.status !== 'ok') {
        const skew = Math.round((Date.parse(response.headers.get('date')) - Date.now()) / 1000);
        if (Number.isFinite(skew)) console.error('Server clock difference (seconds):', skew);
        console.error('HTTP', response.status, publicOnly ? 'Public API unavailable' : reason(data));
        throw Error('Reported');
    }
    return data;
}
try {
    if (publicOnly) {
        console.log('Checking public API without keys...');
        await get('/margin/markets/list');
        console.log('Public API OK');
        process.exit(0);
    }
    if (!/^[\w-]{43}=?$/.test(secret ?? '')) throw Error('Invalid key format');
    pair = checkedPair(inputPublic, secret);
    if (test) {
        for (const [a,b,expected] of [[secret,pair.pub,'Keys reversed'],[pair.pub,randomBytes(32).toString('base64url'),'Key pair mismatch']]) {
            try { checkedPair(a,b); throw Error('Expected failure'); }
            catch (e) { if (e.message !== expected) throw e; }
        }
        headers('/margin/v2/delegation-limit?market=BTCUSDT');
        for (const [detail, expected] of [['Invalid signature','Server rejected'], ['IP not allowed','Check allowed'], ['Permission denied.', 'Check READ'], ['unknown', 'No specific']]) {
            if (!reason({detail}).startsWith(expected)) throw Error('Diagnostic failed');
        }
        console.log('Offline signing and diagnostics OK');
    } else {
        console.log('Key pair OK');
        const {markets} = await get('/margin/markets/list');
        const pairs = Object.keys(markets).filter(k => k.endsWith('USDT'));
        console.log('USDT margin markets:', pairs.length);
        for (const coin of ['BTC','ETH','SOL','DOGE','ZEC']) {
            const market = coin + 'USDT';
            if (!markets[market]) continue;
            const {limits} = await get('/margin/v2/delegation-limit?market=' + market);
            const max = markets[market].maxLeverage;
            if (!process.argv.includes('--verbose')) {
                const atMax = side => limits[side]?.find(row => Number(row.leverage) === Number(max))?.limit ?? 'N/A';
                console.log(coin, max + 'x | Buy:', atMax('buy'), 'USDT | Sell:', atMax('sell'), coin);
                continue;
            }
            console.log(market, 'Max leverage:', max);
            for (const side of ['buy','sell']) {
                console.log(side, side === 'buy' ? 'USDT' : coin,
                    limits[side].map(({leverage,limit}) => Number(leverage)+'x='+Number(limit)).join('  '));
            }
        }
    }
} catch (error) {
    if (['Same key entered twice','Invalid key format','Keys reversed','Key pair mismatch'].includes(error.message)) {
        console.error(error.message, '- stopped locally, nothing sent.');
    } else if (error.message !== 'Reported') {
        const code = error.cause?.code;
        const timedOut = error.name === 'TimeoutError' || ['ETIMEDOUT','UND_ERR_CONNECT_TIMEOUT'].includes(code);
        console.error(timedOut ? 'Connection timeout' : ['ENOTFOUND','EAI_AGAIN','ECONNRESET','ECONNREFUSED'].includes(code) ? code : 'Request failed',
            publicOnly ? '- public connection failed before key entry.' : '- account access not verified.');
    }
    process.exitCode = 1;
}
