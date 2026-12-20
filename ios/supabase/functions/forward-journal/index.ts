import { createCloudJournal } from '../../../ForwardServer/cloud-journal.mjs';
import { createForwardAPNs } from '../../../ForwardServer/forward-apns.mjs';

declare const Deno: {
    env: { get(key: string): string | undefined };
    serve(handler: (request: Request) => Response | Promise<Response>): unknown;
};

const projectURL = Deno.env.get('SUPABASE_URL');
const keys = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}');
const secretKey = Object.values(keys).find((key: unknown): key is string =>
    typeof key === 'string' && key.startsWith('sb_secret_'));
const marketURL = Deno.env.get('FORWARD_MARKET_URL') ?? 'https://remix-remix-structura-6724.ai.studio';

if (!projectURL || !secretKey) {
    throw new Error('The forward journal needs its Supabase project environment');
}

const sendPush = createForwardAPNs({
    teamID: Deno.env.get('FORWARD_APNS_TEAM_ID'),
    keyID: Deno.env.get('FORWARD_APNS_KEY_ID'),
    privateKey: Deno.env.get('FORWARD_APNS_PRIVATE_KEY'),
    topic: 'com.mojtaba.mobitexcode123',
});

Deno.serve(createCloudJournal({ projectURL, secretKey, marketURL, sendPush }));
