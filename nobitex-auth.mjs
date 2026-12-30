import { createPublicKey, createPrivateKey, sign, verify } from 'node:crypto';
function privateKey(seed) {
    return createPrivateKey({
        format: 'der', type: 'pkcs8',
        key: Buffer.concat([Buffer.from('302e020100300506032b657004220420','hex'), Buffer.from(seed,'base64url')])
    });
}
function publicValue(key) {
    return createPublicKey(key).export({format:'jwk'}).x;
}
export function checkedPair(publicInput, seed) {
    if (![publicInput, seed].every(v => /^[\w-]{43}=?$/.test(v ?? ''))) throw Error('Invalid key format');
    if (publicInput.replace(/=$/, '') === seed.replace(/=$/, '')) throw Error('Same key entered twice');
    const key = privateKey(seed);
    const expected = publicValue(key);
    if (expected !== publicInput.replace(/=$/, '')) {
        const reversed = publicValue(privateKey(publicInput)) === seed.replace(/=$/, '');
        throw Error(reversed ? 'Keys reversed' : 'Key pair mismatch');
    }
    return {key, pub: expected + '='};
}
export function signedHeaders(pair, path, method = 'GET', body = '') {
    const {key, pub} = pair;
    const timestamp = String(Math.floor(Date.now()/1000));
    const message = Buffer.from(timestamp + method + path + body);
    const signature = sign(null, message, key);
    if (!verify(null, message, createPublicKey(key), signature)) throw Error('Signature failed');
    return {
        'User-Agent': 'TraderBot/Structura-1.0', 'Nobitex-Key': pub,
        'Nobitex-Timestamp': timestamp,
        'Nobitex-Signature': signature.toString('base64').replaceAll('+','-').replaceAll('/','_')
    };
}
