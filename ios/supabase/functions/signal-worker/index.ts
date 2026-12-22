import { createSignalWorker } from '../../../ForwardServer/signal-worker.mjs';

declare const Deno: {
    env: { get(key: string): string | undefined };
    serve(handler: (request: Request) => Response | Promise<Response>): unknown;
};

const projectURL = Deno.env.get('SUPABASE_URL');
const keys = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}');
const secretKey = Object.values(keys).find((key: unknown): key is string =>
    typeof key === 'string' && key.startsWith('sb_secret_'));
const marketURL = Deno.env.get('FORWARD_MARKET_URL') ?? 'https://remix-remix-structura-6724.ai.studio';

if (!projectURL || !secretKey) throw new Error('Signal worker needs its Supabase project environment');
Deno.serve(createSignalWorker({ projectURL, secretKey, marketURL,
    botToken: Deno.env.get('SIGNAL_TELEGRAM_BOT_TOKEN'),
    chatId: Deno.env.get('SIGNAL_TELEGRAM_CHAT_ID') }));
