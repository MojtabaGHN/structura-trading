import type { TimeframeId } from '../types/market.ts';

export type SymbolCategory =
  | 'crypto'
  | 'crypto_btc'
  | 'crypto_irr'
  | 'stocks'
  | 'forex'
  | 'indices'
  | 'iran_stocks';

export interface SymbolDefinition {
  id: string;
  ticker: string;
  name: string;
  faName: string;
  category: SymbolCategory;
  exchange: string;
  quote: string;
  provider:
    | 'binance'
    | 'btc_cross'
    | 'yahoo'
    | 'index'
    | 'iran_gold'
    | 'iran_fx'
    | 'iran_crypto'
    | 'brsapi';
  upstreamSymbol?: string;
  supportedTimeframes?: TimeframeId[];
  unit?: 'usd' | 'percent' | 'billions' | 'irr' | 'tmn';
  precision: number;
  minMove: number;
  hasReferenceStudy?: boolean;
  referenceImage?: string;
  referenceId?: string;
}

export const SYMBOL_CATEGORIES: Array<{ id: 'all' | SymbolCategory; label: string }> = [
  { id: 'all', label: 'همه' },
  { id: 'crypto', label: '۴۹ کریپتو (USDT)' },
  { id: 'crypto_btc', label: '۴۸ کریپتو (BTC)' },
  { id: 'crypto_irr', label: '۲۰ نوبیتکس (ریال)' },
  { id: 'iran_stocks', label: 'بورس ایران' },
  { id: 'stocks', label: 'سهام آمریکا' },
  { id: 'forex', label: 'فارکس، طلا و ارز ایران' },
  { id: 'indices', label: 'دامیننس و توتال' },
];

export const SYMBOL_CATALOG: SymbolDefinition[] = [
  // ─── 1. Crypto Market Cap Indices & Dominance (7) ──────────────────────────
  {
    id: 'BTC.D',
    ticker: 'BTC.D',
    name: 'Bitcoin Dominance',
    faName: 'دامیننس بیت‌کوین',
    category: 'indices',
    exchange: 'CRYPTOCAP',
    quote: '%',
    provider: 'index',
    unit: 'percent',
    precision: 2,
    minMove: 0.01,
  },
  {
    id: 'USDT.D',
    ticker: 'USDT.D',
    name: 'Tether Dominance',
    faName: 'دامیننس تتر',
    category: 'indices',
    exchange: 'CRYPTOCAP',
    quote: '%',
    provider: 'index',
    unit: 'percent',
    precision: 2,
    minMove: 0.01,
  },
  {
    id: 'TOTAL',
    ticker: 'TOTAL',
    name: 'Total Crypto Market Cap',
    faName: 'توتال · کل بازار کریپتو',
    category: 'indices',
    exchange: 'CRYPTOCAP',
    quote: 'USD B',
    provider: 'index',
    unit: 'billions',
    precision: 2,
    minMove: 0.01,
  },
  {
    id: 'TOTAL1',
    ticker: 'TOTAL1',
    name: 'Total ex-Stablecoins',
    faName: 'توتال ۱ · بدون استیبل‌کوین‌ها',
    category: 'indices',
    exchange: 'CRYPTOCAP',
    quote: 'USD B',
    provider: 'index',
    unit: 'billions',
    precision: 2,
    minMove: 0.01,
  },
  {
    id: 'TOTAL2',
    ticker: 'TOTAL2',
    name: 'Total ex-Bitcoin',
    faName: 'توتال ۲ · بدون بیت‌کوین',
    category: 'indices',
    exchange: 'CRYPTOCAP',
    quote: 'USD B',
    provider: 'index',
    unit: 'billions',
    precision: 2,
    minMove: 0.01,
  },
  {
    id: 'TOTAL3',
    ticker: 'TOTAL3',
    name: 'Total ex-BTC & ETH',
    faName: 'توتال ۳ · بدون بیت‌کوین و اتریوم',
    category: 'indices',
    exchange: 'CRYPTOCAP',
    quote: 'USD B',
    provider: 'index',
    unit: 'billions',
    precision: 2,
    minMove: 0.01,
  },
  {
    id: 'OTHERS',
    ticker: 'OTHERS',
    name: 'Market Cap ex-Top 10',
    faName: 'آدرز · بدون ۱۰ کوین برتر',
    category: 'indices',
    exchange: 'CRYPTOCAP',
    quote: 'USD B',
    provider: 'index',
    unit: 'billions',
    precision: 2,
    minMove: 0.01,
  },

  // ─── 2. Major Forex Pairs, Metals & Dollar Index (18) ──────────────────────
  {
    id: 'XAUUSD',
    ticker: 'XAU/USD',
    name: 'Gold / U.S. Dollar',
    faName: 'طلا / دلار',
    category: 'forex',
    exchange: 'Spot CFD',
    quote: 'USD',
    provider: 'yahoo',
    upstreamSymbol: 'GC=F',
    precision: 2,
    minMove: 0.01,
    hasReferenceStudy: true,
    referenceImage: '/assets/aistudio/XAU_USD_2026-12-05_13-17-09_1cb6a090.png',
    referenceId: 'xauusd',
  },
  {
    id: 'GOLD18IRR',
    ticker: 'GOLD18IR',
    name: 'Iran 18K Gold Gram (Rial)',
    faName: 'گرم طلای ۱۸ عیار (ریال)',
    category: 'forex',
    exchange: 'TGJU',
    quote: 'IRR',
    provider: 'iran_gold',
    unit: 'irr',
    precision: 0,
    minMove: 1000,
  },
  {
    id: 'USDTTMN',
    ticker: 'USDTIR',
    name: 'Tether / Iranian Toman',
    faName: 'تتر / تومان',
    category: 'forex',
    exchange: 'Wallex / Bitpin',
    quote: 'TMN',
    provider: 'iran_fx',
    unit: 'tmn',
    precision: 0,
    minMove: 10,
  },
  {
    id: 'USDTMN',
    ticker: 'USDIR',
    name: 'US Dollar / Iranian Toman',
    faName: 'دلار آزاد / تومان',
    category: 'forex',
    exchange: 'TGJU',
    quote: 'TMN',
    provider: 'iran_fx',
    unit: 'tmn',
    precision: 0,
    minMove: 10,
  },
  {
    id: 'XAGUSD',
    ticker: 'XAG/USD',
    name: 'Silver / U.S. Dollar',
    faName: 'نقره / دلار',
    category: 'forex',
    exchange: 'Spot CFD',
    quote: 'USD',
    provider: 'yahoo',
    upstreamSymbol: 'SI=F',
    precision: 3,
    minMove: 0.001,
  },
  {
    id: 'DXY',
    ticker: 'DXY',
    name: 'US Dollar Index',
    faName: 'شاخص دلار آمریکا',
    category: 'forex',
    exchange: 'ICE',
    quote: 'PTS',
    provider: 'yahoo',
    upstreamSymbol: 'DX-Y.NYB',
    precision: 3,
    minMove: 0.001,
  },
  {
    id: 'EURUSD',
    ticker: 'EUR/USD',
    name: 'Euro / US Dollar',
    faName: 'یورو / دلار',
    category: 'forex',
    exchange: 'FX',
    quote: 'USD',
    provider: 'yahoo',
    upstreamSymbol: 'EURUSD=X',
    precision: 5,
    minMove: 0.00001,
  },
  {
    id: 'GBPUSD',
    ticker: 'GBP/USD',
    name: 'British Pound / US Dollar',
    faName: 'پوند / دلار',
    category: 'forex',
    exchange: 'FX',
    quote: 'USD',
    provider: 'yahoo',
    upstreamSymbol: 'GBPUSD=X',
    precision: 5,
    minMove: 0.00001,
  },
  {
    id: 'USDJPY',
    ticker: 'USD/JPY',
    name: 'US Dollar / Japanese Yen',
    faName: 'دلار / ین ژاپن',
    category: 'forex',
    exchange: 'FX',
    quote: 'JPY',
    provider: 'yahoo',
    upstreamSymbol: 'JPY=X',
    precision: 3,
    minMove: 0.001,
  },
  {
    id: 'USDCHF',
    ticker: 'USD/CHF',
    name: 'US Dollar / Swiss Franc',
    faName: 'دلار / فرانک سوئیس',
    category: 'forex',
    exchange: 'FX',
    quote: 'CHF',
    provider: 'yahoo',
    upstreamSymbol: 'CHF=X',
    precision: 5,
    minMove: 0.00001,
  },
  {
    id: 'USDCAD',
    ticker: 'USD/CAD',
    name: 'US Dollar / Canadian Dollar',
    faName: 'دلار / دلار کانادا',
    category: 'forex',
    exchange: 'FX',
    quote: 'CAD',
    provider: 'yahoo',
    upstreamSymbol: 'CAD=X',
    precision: 5,
    minMove: 0.00001,
  },
  {
    id: 'AUDUSD',
    ticker: 'AUD/USD',
    name: 'Australian Dollar / US Dollar',
    faName: 'دلار استرالیا / دلار',
    category: 'forex',
    exchange: 'FX',
    quote: 'USD',
    provider: 'yahoo',
    upstreamSymbol: 'AUDUSD=X',
    precision: 5,
    minMove: 0.00001,
  },
  {
    id: 'NZDUSD',
    ticker: 'NZD/USD',
    name: 'New Zealand Dollar / US Dollar',
    faName: 'دلار نیوزیلند / دلار',
    category: 'forex',
    exchange: 'FX',
    quote: 'USD',
    provider: 'yahoo',
    upstreamSymbol: 'NZDUSD=X',
    precision: 5,
    minMove: 0.00001,
  },
  {
    id: 'EURGBP',
    ticker: 'EUR/GBP',
    name: 'Euro / British Pound',
    faName: 'یورو / پوند',
    category: 'forex',
    exchange: 'FX',
    quote: 'GBP',
    provider: 'yahoo',
    upstreamSymbol: 'EURGBP=X',
    precision: 5,
    minMove: 0.00001,
  },
  {
    id: 'EURJPY',
    ticker: 'EUR/JPY',
    name: 'Euro / Japanese Yen',
    faName: 'یورو / ین ژاپن',
    category: 'forex',
    exchange: 'FX',
    quote: 'JPY',
    provider: 'yahoo',
    upstreamSymbol: 'EURJPY=X',
    precision: 3,
    minMove: 0.001,
  },
  {
    id: 'GBPJPY',
    ticker: 'GBP/JPY',
    name: 'British Pound / Japanese Yen',
    faName: 'پوند / ین ژاپن',
    category: 'forex',
    exchange: 'FX',
    quote: 'JPY',
    provider: 'yahoo',
    upstreamSymbol: 'GBPJPY=X',
    precision: 3,
    minMove: 0.001,
  },
  {
    id: 'EURCHF',
    ticker: 'EUR/CHF',
    name: 'Euro / Swiss Franc',
    faName: 'یورو / فرانک سوئیس',
    category: 'forex',
    exchange: 'FX',
    quote: 'CHF',
    provider: 'yahoo',
    upstreamSymbol: 'EURCHF=X',
    precision: 5,
    minMove: 0.00001,
  },
  {
    id: 'AUDJPY',
    ticker: 'AUD/JPY',
    name: 'Australian Dollar / Japanese Yen',
    faName: 'دلار استرالیا / ین',
    category: 'forex',
    exchange: 'FX',
    quote: 'JPY',
    provider: 'yahoo',
    upstreamSymbol: 'AUDJPY=X',
    precision: 3,
    minMove: 0.001,
  },
  {
    id: 'CADJPY',
    ticker: 'CAD/JPY',
    name: 'Canadian Dollar / Japanese Yen',
    faName: 'دلار کانادا / ین',
    category: 'forex',
    exchange: 'FX',
    quote: 'JPY',
    provider: 'yahoo',
    upstreamSymbol: 'CADJPY=X',
    precision: 3,
    minMove: 0.001,
  },
  {
    id: 'EURAUD',
    ticker: 'EUR/AUD',
    name: 'Euro / Australian Dollar',
    faName: 'یورو / دلار استرالیا',
    category: 'forex',
    exchange: 'FX',
    quote: 'AUD',
    provider: 'yahoo',
    upstreamSymbol: 'EURAUD=X',
    precision: 5,
    minMove: 0.00001,
  },

  // ─── 2.5 Major US Stocks & Equity Indices (10) ─────────────────────────────
  { id: 'NVDA', ticker: 'NVDA', name: 'NVIDIA', faName: 'سهام انویدیا', category: 'stocks', exchange: 'NASDAQ', quote: 'USD', provider: 'yahoo', upstreamSymbol: 'NVDA', precision: 2, minMove: 0.01 },
  { id: 'AAPL', ticker: 'AAPL', name: 'Apple', faName: 'سهام اپل', category: 'stocks', exchange: 'NASDAQ', quote: 'USD', provider: 'yahoo', upstreamSymbol: 'AAPL', precision: 2, minMove: 0.01 },
  { id: 'TSLA', ticker: 'TSLA', name: 'Tesla', faName: 'سهام تسلا', category: 'stocks', exchange: 'NASDAQ', quote: 'USD', provider: 'yahoo', upstreamSymbol: 'TSLA', precision: 2, minMove: 0.01 },
  { id: 'MSFT', ticker: 'MSFT', name: 'Microsoft', faName: 'سهام مایکروسافت', category: 'stocks', exchange: 'NASDAQ', quote: 'USD', provider: 'yahoo', upstreamSymbol: 'MSFT', precision: 2, minMove: 0.01 },
  { id: 'AMZN', ticker: 'AMZN', name: 'Amazon', faName: 'سهام آمازون', category: 'stocks', exchange: 'NASDAQ', quote: 'USD', provider: 'yahoo', upstreamSymbol: 'AMZN', precision: 2, minMove: 0.01 },
  { id: 'GOOGL', ticker: 'GOOGL', name: 'Alphabet (Google)', faName: 'سهام گوگل', category: 'stocks', exchange: 'NASDAQ', quote: 'USD', provider: 'yahoo', upstreamSymbol: 'GOOGL', precision: 2, minMove: 0.01 },
  { id: 'META', ticker: 'META', name: 'Meta Platforms', faName: 'سهام متا', category: 'stocks', exchange: 'NASDAQ', quote: 'USD', provider: 'yahoo', upstreamSymbol: 'META', precision: 2, minMove: 0.01 },
  { id: 'AMD', ticker: 'AMD', name: 'AMD', faName: 'سهام ای‌ام‌دی', category: 'stocks', exchange: 'NASDAQ', quote: 'USD', provider: 'yahoo', upstreamSymbol: 'AMD', precision: 2, minMove: 0.01 },
  { id: 'SPX', ticker: 'S&P 500', name: 'S&P 500 Index', faName: 'شاخص S&P 500', category: 'stocks', exchange: 'US', quote: 'PTS', provider: 'yahoo', upstreamSymbol: '^GSPC', precision: 2, minMove: 0.01 },
  { id: 'NDX', ticker: 'NASDAQ 100', name: 'Nasdaq 100 Index', faName: 'شاخص نزدک ۱۰۰', category: 'stocks', exchange: 'US', quote: 'PTS', provider: 'yahoo', upstreamSymbol: '^NDX', precision: 2, minMove: 0.01 },

  // ─── 2.6 Iranian Stock Market — Top 51 TSE/IFB Liquid Symbols & Flagship ETFs (1D Adjusted via Mofid/BrsApi) ─
  { id: 'فولاد', ticker: 'فولاد', name: 'Mobarakeh Steel', faName: 'فولاد مبارکه اصفهان', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'فملی', ticker: 'فملی', name: 'National Iranian Copper Industries', faName: 'ملی صنایع مس ایران', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'شستا', ticker: 'شستا', name: 'Social Security Investment', faName: 'سرمایه‌گذاری تأمین اجتماعی', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'فارس', ticker: 'فارس', name: 'Persian Gulf Petrochemical', faName: 'صنایع پتروشیمی خلیج فارس', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'شبندر', ticker: 'شبندر', name: 'Bandar Abbas Oil Refining', faName: 'پالایش نفت بندرعباس', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'شپنا', ticker: 'شپنا', name: 'Isfahan Oil Refining', faName: 'پالایش نفت اصفهان', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'وبملت', ticker: 'وبملت', name: 'Bank Mellat', faName: 'بانک ملت', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'وتجارت', ticker: 'وتجارت', name: 'Tejarat Bank', faName: 'بانک تجارت', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'خودرو', ticker: 'خودرو', name: 'Iran Khodro', faName: 'ایران خودرو', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'خساپا', ticker: 'خساپا', name: 'SAIPA', faName: 'سایپا', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'کگل', ticker: 'کگل', name: 'Golgohar Mining', faName: 'معدنی و صنعتی گل‌گهر', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'کچاد', ticker: 'کچاد', name: 'Chadormalu Mining', faName: 'معدنی و صنعتی چادرملو', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'فخوز', ticker: 'فخوز', name: 'Khuzestan Steel', faName: 'فولاد خوزستان', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'ذوب', ticker: 'ذوب', name: 'Esfahan Steel', faName: 'ذوب‌آهن اصفهان', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'کاوه', ticker: 'کاوه', name: 'Kaveh South Steel', faName: 'فولاد کاوه جنوب کیش', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'فخاس', ticker: 'فخاس', name: 'Khorasan Steel', faName: 'فولاد خراسان', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'کگهر', ticker: 'کگهر', name: 'Gohar Zamin Iron Ore', faName: 'سنگ‌آهن گهرزمین', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'ارفع', ticker: 'ارفع', name: 'Arfa Iron & Steel', faName: 'آهن و فولاد ارفع', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'شتران', ticker: 'شتران', name: 'Tehran Oil Refining', faName: 'پالایش نفت تهران', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'شبریز', ticker: 'شبریز', name: 'Tabriz Oil Refining', faName: 'پالایش نفت تبریز', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'شراز', ticker: 'شراز', name: 'Shiraz Oil Refining', faName: 'پالایش نفت شیراز', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'شبهرن', ticker: 'شبهرن', name: 'Behran Oil', faName: 'نفت بهران', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'نوری', ticker: 'نوری', name: 'Nouri Petrochemical', faName: 'پتروشیمی نوری', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'شپدیس', ticker: 'شپدیس', name: 'Pardis Petrochemical', faName: 'پتروشیمی پردیس', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'زاگرس', ticker: 'زاگرس', name: 'Zagros Petrochemical', faName: 'پتروشیمی زاگرس', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'پارس', ticker: 'پارس', name: 'Pars Petrochemical', faName: 'پتروشیمی پارس', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'آریا', ticker: 'آریا', name: 'Arya Sasol Polymer', faName: 'پلیمر آریا ساسول', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'بوعلی', ticker: 'بوعلی', name: 'Bu-Ali Sina Petrochemical', faName: 'پتروشیمی بوعلی سینا', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'جم', ticker: 'جم', name: 'Jam Petrochemical', faName: 'پتروشیمی جم', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'شگویا', ticker: 'شگویا', name: 'Shahid Tondgooyan Petro', faName: 'پتروشیمی شهید تندگویان', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'مارون', ticker: 'مارون', name: 'Marun Petrochemical', faName: 'پتروشیمی مارون', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'کرماشا', ticker: 'کرماشا', name: 'Kermanshah Petrochemical', faName: 'پتروشیمی کرمانشاه', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'وبصادر', ticker: 'وبصادر', name: 'Bank Saderat Iran', faName: 'بانک صادرات ایران', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'وپاسار', ticker: 'وپاسار', name: 'Bank Pasargad', faName: 'بانک پاسارگاد', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'وکار', ticker: 'وکار', name: 'Karafarin Bank', faName: 'بانک کارآفرین', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'وسینا', ticker: 'وسینا', name: 'Sina Bank', faName: 'بانک سینا', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'وغدیر', ticker: 'وغدیر', name: 'Ghadir Investment', faName: 'سرمایه‌گذاری غدیر', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'تاپیکو', ticker: 'تاپیکو', name: 'Tapico Holding', faName: 'سرمایه‌گذاری نفت و گاز تأمین', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'ومعادن', ticker: 'ومعادن', name: 'Metals & Mining Inv', faName: 'سرمایه‌گذاری توسعه معادن و فلزات', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'ومپنا', ticker: 'ومپنا', name: 'MAPNA Investment', faName: 'سرمایه‌گذاری مپنا', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'خگستر', ticker: 'خگستر', name: 'IKCO Investment', faName: 'گسترش سرمایه‌گذاری ایران خودرو', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'رمپنا', ticker: 'رمپنا', name: 'MAPNA Group', faName: 'گروه مپنا', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'اخابر', ticker: 'اخابر', name: 'TCI Telecom', faName: 'مخابرات ایران', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'همراه', ticker: 'همراه', name: 'MCI Mobile', faName: 'ارتباطات سیار ایران', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'تایرا', ticker: 'تایرا', name: 'Iran Tractor Mfg', faName: 'تراکتورسازی ایران', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'سفارس', ticker: 'سفارس', name: 'Fars & Khuzestan Cement', faName: 'سیمان فارس و خوزستان', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'برکت', ticker: 'برکت', name: 'Barkat Pharmaceutical', faName: 'گروه دارویی برکت', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'عیار', ticker: 'عیار', name: 'Ayar Gold ETF', faName: 'صندوق طلای عیار مفید', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'طلا', ticker: 'طلا', name: 'Lotus Gold ETF', faName: 'صندوق طلای لوتوس', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'اهرم', ticker: 'اهرم', name: 'Ahrom Leveraged ETF', faName: 'صندوق اهرمی کاریزما', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },
  { id: 'شتاب', ticker: 'شتاب', name: 'Shetab Leveraged ETF', faName: 'صندوق اهرمی شتاب آگاه', category: 'iran_stocks', exchange: 'TSE', quote: 'IRR', provider: 'brsapi', supportedTimeframes: ['1d'], unit: 'irr', precision: 0, minMove: 1 },

  // ─── 3. Top 49 Cryptocurrencies (Binance Spot USDT Pairs) ──────────────────
  { id: 'BTCUSDT', ticker: 'BTC/USDT', name: 'Bitcoin', faName: 'بیت‌کوین', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01, hasReferenceStudy: true, referenceImage: '/assets/aistudio/BTCUSDT_2026-12-05_13-15-56_31086634.png', referenceId: 'btcusdt' },
  { id: 'ETHUSDT', ticker: 'ETH/USDT', name: 'Ethereum', faName: 'اتریوم', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01, hasReferenceStudy: true, referenceImage: '/assets/aistudio/ETHUSDT_2026-12-05_13-18-38_eee86868.png', referenceId: 'ethusdt' },
  { id: 'BNBUSDT', ticker: 'BNB/USDT', name: 'BNB', faName: 'بایننس کوین', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01 },
  { id: 'XRPUSDT', ticker: 'XRP/USDT', name: 'XRP', faName: 'ریپل', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'SOLUSDT', ticker: 'SOL/USDT', name: 'Solana', faName: 'سولانا', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01 },
  { id: 'TRXUSDT', ticker: 'TRX/USDT', name: 'TRON', faName: 'ترون', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'DOGEUSDT', ticker: 'DOGE/USDT', name: 'Dogecoin', faName: 'دوج‌کوین', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 5, minMove: 0.00001 },
  { id: 'ADAUSDT', ticker: 'ADA/USDT', name: 'Cardano', faName: 'کاردانو', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'BCHUSDT', ticker: 'BCH/USDT', name: 'Bitcoin Cash', faName: 'بیت‌کوین کش', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01 },
  { id: 'LINKUSDT', ticker: 'LINK/USDT', name: 'Chainlink', faName: 'چین‌لینک', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'AVAXUSDT', ticker: 'AVAX/USDT', name: 'Avalanche', faName: 'آوالانچ', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01 },
  { id: 'XLMUSDT', ticker: 'XLM/USDT', name: 'Stellar', faName: 'استلار', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'SUIUSDT', ticker: 'SUI/USDT', name: 'Sui', faName: 'سویی', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'HBARUSDT', ticker: 'HBAR/USDT', name: 'Hedera', faName: 'هدرا', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 5, minMove: 0.00001 },
  { id: 'LTCUSDT', ticker: 'LTC/USDT', name: 'Litecoin', faName: 'لایت‌کوین', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01 },
  { id: 'SHIBUSDT', ticker: 'SHIB/USDT', name: 'Shiba Inu', faName: 'شیبا اینو', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 8, minMove: 0.00000001 },
  { id: 'DOTUSDT', ticker: 'DOT/USDT', name: 'Polkadot', faName: 'پولکادات', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'UNIUSDT', ticker: 'UNI/USDT', name: 'Uniswap', faName: 'یونی‌سواپ', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'AAVEUSDT', ticker: 'AAVE/USDT', name: 'Aave', faName: 'آوه', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01 },
  { id: 'PEPEUSDT', ticker: 'PEPE/USDT', name: 'Pepe', faName: 'پپه', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 8, minMove: 0.00000001 },
  { id: 'NEARUSDT', ticker: 'NEAR/USDT', name: 'NEAR Protocol', faName: 'نیر پروتکل', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'APTUSDT', ticker: 'APT/USDT', name: 'Aptos', faName: 'آپتوس', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'ICPUSDT', ticker: 'ICP/USDT', name: 'Internet Computer', faName: 'اینترنت کامپیوتر', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'ETCUSDT', ticker: 'ETC/USDT', name: 'Ethereum Classic', faName: 'اتریوم کلاسیک', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01 },
  { id: 'POLUSDT', ticker: 'POL/USDT', name: 'Polygon', faName: 'پالیگان', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'RENDERUSDT', ticker: 'RENDER/USDT', name: 'Render', faName: 'رندر', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'TAOUSDT', ticker: 'TAO/USDT', name: 'Bittensor', faName: 'بیت‌تنسور', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01 },
  { id: 'FETUSDT', ticker: 'FET/USDT', name: 'ASI Alliance', faName: 'فچ‌ای‌آی', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'ARBUSDT', ticker: 'ARB/USDT', name: 'Arbitrum', faName: 'آربیتروم', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'OPUSDT', ticker: 'OP/USDT', name: 'Optimism', faName: 'آپتیمیزم', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'ATOMUSDT', ticker: 'ATOM/USDT', name: 'Cosmos', faName: 'کازماس', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'FILUSDT', ticker: 'FIL/USDT', name: 'Filecoin', faName: 'فایل‌کوین', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'ALGOUSDT', ticker: 'ALGO/USDT', name: 'Algorand', faName: 'الگورند', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'VETUSDT', ticker: 'VET/USDT', name: 'VeChain', faName: 'وی‌چین', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 5, minMove: 0.00001 },
  { id: 'INJUSDT', ticker: 'INJ/USDT', name: 'Injective', faName: 'اینجکتیو', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'STXUSDT', ticker: 'STX/USDT', name: 'Stacks', faName: 'استکس', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'IMXUSDT', ticker: 'IMX/USDT', name: 'Immutable', faName: 'ایمیوتبل', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'WLDUSDT', ticker: 'WLD/USDT', name: 'Worldcoin', faName: 'ورلدکوین', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'GRTUSDT', ticker: 'GRT/USDT', name: 'The Graph', faName: 'د گراف', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 5, minMove: 0.00001 },
  { id: 'TIAUSDT', ticker: 'TIA/USDT', name: 'Celestia', faName: 'سلستیا', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'SEIUSDT', ticker: 'SEI/USDT', name: 'Sei', faName: 'سی', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'RUNEUSDT', ticker: 'RUNE/USDT', name: 'THORChain', faName: 'تورچین', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'THETAUSDT', ticker: 'THETA/USDT', name: 'Theta Network', faName: 'تتا', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'BONKUSDT', ticker: 'BONK/USDT', name: 'Bonk', faName: 'بونک', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 8, minMove: 0.00000001 },
  { id: 'FLOKIUSDT', ticker: 'FLOKI/USDT', name: 'Floki', faName: 'فلوکی', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 7, minMove: 0.0000001 },
  { id: 'WIFUSDT', ticker: 'WIF/USDT', name: 'dogwifhat', faName: 'ویف', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'LDOUSDT', ticker: 'LDO/USDT', name: 'Lido DAO', faName: 'لیدو دائو', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 4, minMove: 0.0001 },
  { id: 'PENDLEUSDT', ticker: 'PENDLE/USDT', name: 'Pendle', faName: 'پندل', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 3, minMove: 0.001 },
  { id: 'MKRUSDT', ticker: 'MKR/USDT', name: 'Maker', faName: 'میکر', category: 'crypto', exchange: 'Binance', quote: 'USDT', provider: 'binance', precision: 2, minMove: 0.01 },
];

// Native live Binance Spot *BTC pairs verified on Binance exchangeInfo
const NATIVE_BINANCE_BTC_PAIRS = new Set<string>([
  'ETHBTC', 'BNBBTC', 'XRPBTC', 'SOLBTC', 'TRXBTC', 'DOGEBTC', 'ADABTC',
  'BCHBTC', 'LINKBTC', 'AVAXBTC', 'SUIBTC', 'HBARBTC', 'LTCBTC', 'DOTBTC',
  'UNIBTC', 'NEARBTC', 'FETBTC', 'ARBBTC', 'FILBTC', 'INJBTC', 'STXBTC', 'WLDBTC',
]);

const HIGH_BTC_VALUE_BASES = new Set<string>(['ETH', 'BNB', 'BCH', 'MKR', 'TAO', 'AAVE']);
const MID_BTC_VALUE_BASES = new Set<string>(['SOL', 'LTC']);
const MICRO_BTC_VALUE_BASES = new Set<string>(['SHIB', 'PEPE', 'BONK', 'FLOKI']);

// ─── 4. All 48 Altcoins paired against BTC (22 native Binance + 26 live USDT/BTC cross) ───
const CRYPTO_BTC_PAIRS: SymbolDefinition[] = SYMBOL_CATALOG.filter(
  (item) => item.category === 'crypto' && item.id !== 'BTCUSDT'
).map((item) => {
  const base = item.id.replace(/USDT$/, '');
  const btcId = `${base}BTC`;
  const isNative = NATIVE_BINANCE_BTC_PAIRS.has(btcId);
  const precision = HIGH_BTC_VALUE_BASES.has(base)
    ? 5
    : MID_BTC_VALUE_BASES.has(base)
      ? 6
      : MICRO_BTC_VALUE_BASES.has(base)
        ? 11
        : 8;
  const minMove = Number(Math.pow(10, -precision).toFixed(precision));
  return {
    id: btcId,
    ticker: `${base}/BTC`,
    name: `${item.name} / BTC`,
    faName: `${item.faName} (جفت BTC)`,
    category: 'crypto_btc' as const,
    exchange: isNative ? 'Binance' : 'Binance Cross',
    quote: 'BTC',
    provider: isNative ? ('binance' as const) : ('btc_cross' as const),
    upstreamSymbol: isNative ? undefined : item.id,
    precision,
    minMove,
  };
});

SYMBOL_CATALOG.push(...CRYPTO_BTC_PAIRS);

// ─── 5. Top 20 High-Volume Nobitex Cryptocurrencies Priced in Iranian Rial (IRR) ───
const NOBITEX_RIAL_SPECS: Array<{
  base: string;
  upstream: string;
  name: string;
  faName: string;
  minMove: number;
}> = [
  { base: 'BTC', upstream: 'BTCUSDT', name: 'Bitcoin', faName: 'بیت‌کوین', minMove: 10000 },
  { base: 'ETH', upstream: 'ETHUSDT', name: 'Ethereum', faName: 'اتریوم', minMove: 1000 },
  { base: 'SOL', upstream: 'SOLUSDT', name: 'Solana', faName: 'سولانا', minMove: 1000 },
  { base: 'XRP', upstream: 'XRPUSDT', name: 'XRP', faName: 'ریپل', minMove: 100 },
  { base: 'BNB', upstream: 'BNBUSDT', name: 'BNB', faName: 'بایننس کوین', minMove: 1000 },
  { base: 'TRX', upstream: 'TRXUSDT', name: 'TRON', faName: 'ترون', minMove: 10 },
  { base: 'DOGE', upstream: 'DOGEUSDT', name: 'Dogecoin', faName: 'دوج‌کوین', minMove: 10 },
  { base: 'ADA', upstream: 'ADAUSDT', name: 'Cardano', faName: 'کاردانو', minMove: 100 },
  { base: 'TON', upstream: 'TONUSDT', name: 'Toncoin', faName: 'تون‌کوین', minMove: 100 },
  { base: 'SHIB', upstream: 'SHIBUSDT', name: 'Shiba Inu', faName: 'شیبا اینو', minMove: 1 },
  { base: 'LTC', upstream: 'LTCUSDT', name: 'Litecoin', faName: 'لایت‌کوین', minMove: 1000 },
  { base: 'BCH', upstream: 'BCHUSDT', name: 'Bitcoin Cash', faName: 'بیت‌کوین کش', minMove: 1000 },
  { base: 'LINK', upstream: 'LINKUSDT', name: 'Chainlink', faName: 'چین‌لینک', minMove: 100 },
  { base: 'AVAX', upstream: 'AVAXUSDT', name: 'Avalanche', faName: 'آوالانچ', minMove: 100 },
  { base: 'DOT', upstream: 'DOTUSDT', name: 'Polkadot', faName: 'پولکادات', minMove: 100 },
  { base: 'XLM', upstream: 'XLMUSDT', name: 'Stellar', faName: 'استلار', minMove: 10 },
  { base: 'SUI', upstream: 'SUIUSDT', name: 'Sui', faName: 'سویی', minMove: 100 },
  { base: 'NEAR', upstream: 'NEARUSDT', name: 'NEAR Protocol', faName: 'نیر پروتکل', minMove: 100 },
  { base: 'UNI', upstream: 'UNIUSDT', name: 'Uniswap', faName: 'یونی‌سواپ', minMove: 100 },
  { base: 'AAVE', upstream: 'AAVEUSDT', name: 'Aave', faName: 'آوه', minMove: 1000 },
];

const NOBITEX_RIAL_PAIRS: SymbolDefinition[] = NOBITEX_RIAL_SPECS.map((spec) => ({
  id: `${spec.base}IRR`,
  ticker: `${spec.base}IR`,
  name: `${spec.name} / Rial`,
  faName: `${spec.faName} (ریال نوبیتکس)`,
  category: 'crypto_irr' as const,
  exchange: 'Nobitex',
  quote: 'IRR',
  provider: 'iran_crypto' as const,
  upstreamSymbol: spec.upstream,
  unit: 'irr' as const,
  precision: 0,
  minMove: spec.minMove,
}));

SYMBOL_CATALOG.push(...NOBITEX_RIAL_PAIRS);

export const SYMBOL_MAP: Record<string, SymbolDefinition> = Object.fromEntries(
  SYMBOL_CATALOG.map((item) => [item.id, item])
);

export interface RelatedPairInfo {
  relatedId: string;
  relatedTicker: string;
  relation: 'inverse' | 'same';
  shortLabel: string;
  tipFa: string;
}

export function getRelatedPairInfo(symbolId: string): RelatedPairInfo | null {
  if (symbolId === 'USDT.D') {
    return {
      relatedId: 'BTCUSDT',
      relatedTicker: 'BTC/USDT',
      relation: 'inverse',
      shortLabel: 'معکوس BTC/USDT',
      tipFa:
        'دامیننس تتر و بیت‌کوین حرکت معکوس دارند (خرید یکی + فروش دیگری = تأیید قوی‌تر). بهتر است هر دو را با هم چک کنید.',
    };
  }
  if (symbolId === 'BTCUSDT') {
    return {
      relatedId: 'USDT.D',
      relatedTicker: 'USDT.D',
      relation: 'inverse',
      shortLabel: 'معکوس USDT.D',
      tipFa:
        'بیت‌کوین و دامیننس تتر حرکت معکوس دارند (خرید یکی + فروش دیگری = تأیید قوی‌تر). بهتر است هر دو را با هم چک کنید.',
    };
  }
  const def = SYMBOL_MAP[symbolId];
  if (!def) return null;
  if (def.category === 'crypto' && symbolId.endsWith('USDT')) {
    const base = symbolId.slice(0, -4);
    const btcId = `${base}BTC`;
    const btcDef = SYMBOL_MAP[btcId];
    if (btcDef) {
      return {
        relatedId: btcId,
        relatedTicker: btcDef.ticker,
        relation: 'same',
        shortLabel: btcDef.ticker,
        tipFa: `هم‌جهتی ${def.ticker} و ${btcDef.ticker} در یک مسیر، قدرت سیگنال را به‌مراتب بیشتر می‌کند.`,
      };
    }
  }
  if (def.category === 'crypto_btc' && symbolId.endsWith('BTC')) {
    const base = symbolId.slice(0, -3);
    const usdtId = `${base}USDT`;
    const usdtDef = SYMBOL_MAP[usdtId];
    if (usdtDef) {
      return {
        relatedId: usdtId,
        relatedTicker: usdtDef.ticker,
        relation: 'same',
        shortLabel: usdtDef.ticker,
        tipFa: `هم‌جهتی ${def.ticker} و ${usdtDef.ticker} در یک مسیر، قدرت سیگنال را به‌مراتب بیشتر می‌کند.`,
      };
    }
  }
  return null;
}

export interface WitnessSpec {
  symbol: string;
  ticker: string;
  faName: string;
  role: 'pair' | 'btc' | 'usdtd' | 'total' | 'total2' | 'total3' | 'btcd';
  relation: 'same' | 'inverse';
}

export function getWitnessSymbols(symbolId: string): WitnessSpec[] {
  const def = SYMBOL_MAP[symbolId];
  if (!def) return [];
  if (def.category !== 'crypto' && def.category !== 'crypto_btc' && def.category !== 'indices') {
    return [];
  }

  const list: WitnessSpec[] = [];
  const push = (
    id: string,
    role: WitnessSpec['role'],
    relation: 'same' | 'inverse'
  ) => {
    if (id === symbolId) return;
    if (list.some((x) => x.symbol === id)) return;
    const s = SYMBOL_MAP[id];
    if (!s) return;
    list.push({
      symbol: s.id,
      ticker: s.ticker,
      faName: s.faName,
      role,
      relation,
    });
  };

  if (symbolId === 'BTCUSDT') {
    push('USDT.D', 'usdtd', 'inverse');
    push('TOTAL', 'total', 'same');
    push('TOTAL1', 'total', 'same');
    push('BTC.D', 'btcd', 'same');
    return list;
  }

  if (symbolId === 'USDT.D') {
    push('BTCUSDT', 'pair', 'inverse');
    push('TOTAL', 'total', 'inverse');
    push('TOTAL2', 'total2', 'inverse');
    push('TOTAL3', 'total3', 'inverse');
    return list;
  }

  if (symbolId === 'BTC.D') {
    push('BTCUSDT', 'btc', 'same');
    push('ETHBTC', 'pair', 'inverse');
    push('TOTAL3', 'total3', 'inverse');
    return list;
  }

  if (symbolId.startsWith('TOTAL')) {
    push('BTCUSDT', 'btc', 'same');
    push('USDT.D', 'usdtd', 'inverse');
    if (symbolId !== 'TOTAL2') push('TOTAL2', 'total2', 'same');
    if (symbolId !== 'TOTAL3') push('TOTAL3', 'total3', 'same');
    return list;
  }

  // Crypto Altcoins (USDT or BTC pairs)
  const rel = getRelatedPairInfo(symbolId);
  if (rel) {
    push(rel.relatedId, 'pair', rel.relation);
  }
  push('BTCUSDT', 'btc', 'same');
  push('USDT.D', 'usdtd', 'inverse');
  if (symbolId === 'ETHUSDT' || symbolId === 'ETHBTC') {
    push('TOTAL2', 'total2', 'same');
    push('TOTAL3', 'total3', 'same');
    push('TOTAL', 'total', 'same');
  } else {
    push('TOTAL2', 'total2', 'same');
    push('TOTAL3', 'total3', 'same');
  }

  return list;
}

export function normalizeSymbolId(raw: string): string {
  let s = raw.trim();
  try {
    if (/%[0-9A-Fa-f]{2}/.test(s)) {
      s = decodeURIComponent(s).trim();
    }
  } catch {
    // Keep original string if percent-encoding is malformed
  }
  const stripped = s.replace(/^(?:TSE|IR|NOBITEX):/i, '').trim();
  if (SYMBOL_MAP[stripped]) return stripped;
  const upperStripped = stripped.toUpperCase();
  if (SYMBOL_MAP[upperStripped]) return upperStripped;
  const compactUpper = upperStripped.replace(/[/\-\s_]/g, '');
  if (SYMBOL_MAP[compactUpper]) return compactUpper;
  if (compactUpper.endsWith('IR')) {
    const alias = compactUpper + 'R';
    if (SYMBOL_MAP[alias]) return alias;
    const toman = compactUpper.slice(0, -2) + 'TMN';
    if (SYMBOL_MAP[toman]) return toman;
  }
  if (compactUpper === 'USDTIRT' || compactUpper === 'USDTIRR' || compactUpper === 'TETHER') {
    return 'USDTTMN';
  }
  if (compactUpper === 'USDIRT' || compactUpper === 'USDIRR' || compactUpper === 'DOLLAR') {
    return 'USDTMN';
  }
  if (compactUpper.endsWith('IRT') || compactUpper.endsWith('RLS')) {
    const irrAlias = `${compactUpper.slice(0, -3)}IRR`;
    if (SYMBOL_MAP[irrAlias]) return irrAlias;
  }
  const upperRaw = s.toUpperCase();
  if (SYMBOL_MAP[upperRaw]) return upperRaw;
  const faNormalized = stripped.replace(/\u064A/g, '\u06CC').replace(/\u0643/g, '\u06A9');
  if (SYMBOL_MAP[faNormalized]) return faNormalized;
  return upperRaw;
}

export function getSymbolInfo(symbol: string): SymbolDefinition {
  const normalized = normalizeSymbolId(symbol);
  return (
    SYMBOL_MAP[symbol] ??
    SYMBOL_MAP[normalized] ?? {
      id: symbol,
      ticker: symbol,
      name: symbol,
      faName: symbol,
      category: 'crypto',
      exchange: 'Market',
      quote: 'USD',
      provider: 'binance',
      precision: 2,
      minMove: 0.01,
    }
  );
}
