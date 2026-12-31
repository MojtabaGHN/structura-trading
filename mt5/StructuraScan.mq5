#property strict
#property version "2.00"

// This script reads quotes on demo accounts only (Vittaverse / WM Markets). No trading or network imports.
bool Demo()
{
    return TerminalInfoInteger(TERMINAL_CONNECTED) &&
           AccountInfoInteger(ACCOUNT_TRADE_MODE)==ACCOUNT_TRADE_MODE_DEMO;
}

bool MatchesTargetSymbol(string symbol)
{
    string label=SymbolInfoString(symbol,SYMBOL_PATH)+" "+SymbolInfoString(symbol,SYMBOL_DESCRIPTION)+" "+symbol;
    StringToLower(label);
    string tokens[32]={
        "crypto","coin","bitcoin","ethereum","ripple","solana","cardano","doge",
        "chainlink","avax","litecoin","polkadot","uniswap","shib","pepe","toncoin",
        "tron","binance","stellar","hedera","near","sui","aptos","arbitrum",
        "xauusd","xagusd","gold","silver","eurusd","gbpusd","usdjpy","usdchf"
    };
    for(int i=0;i<ArraySize(tokens);i++)
        if(StringFind(label,tokens[i])>=0) return true;
    return false;
}

void OnStart()
{
    if(!Demo())
    {
        Alert("Structura: connect to a DEMO account first.");
        return;
    }
    string names[];
    bool added[];
    int count=0;
    int total=SymbolsTotal(false);
    for(int i=0;i<total && !IsStopped();i++)
    {
        string symbol=SymbolName(i,false);
        if(!MatchesTargetSymbol(symbol)) continue;
        ArrayResize(names,count+1);
        ArrayResize(added,count+1);
        names[count]=symbol;
        added[count]=!SymbolInfoInteger(symbol,SYMBOL_SELECT) && SymbolSelect(symbol,true);
        count++;
    }
    if(count==0)
    {
        Alert("Structura: no supported crypto/metal/FX symbols detected on this demo server.");
        return;
    }
    string server=AccountInfoString(ACCOUNT_SERVER);
    StringReplace(server," ","_");
    string file="StructuraScan-"+server+"-"+IntegerToString((long)TimeLocal())+".csv";
    int handle=FileOpen(file,FILE_CSV|FILE_WRITE|FILE_ANSI,',',CP_UTF8);
    int valid=0, tight=0, microRisk=0;
    if(handle!=INVALID_HANDLE)
    {
        FileWrite(handle,"symbol","path","description","quote_time","bid","ask","spread_pct",
                  "tick_size","digits","min_lot","lot_step","contract_size","quote_currency",
                  "min_notional_quote","risk_at_0_5pct_stop","stop_distance_points","trade_mode","sl","tp");
        for(int wait=0;wait<35 && !IsStopped() && Demo();wait++)
            Sleep(100);
        for(int i=0;i<count && !IsStopped() && Demo();i++)
        {
            string s=names[i];
            MqlTick tick={};
            bool ok=SymbolInfoTick(s,tick) && tick.bid>0 && tick.ask>=tick.bid && tick.time>0;
            double lot=SymbolInfoDouble(s,SYMBOL_VOLUME_MIN);
            double contract=SymbolInfoDouble(s,SYMBOL_TRADE_CONTRACT_SIZE);
            double tickSize=SymbolInfoDouble(s,SYMBOL_TRADE_TICK_SIZE);
            int digits=(int)SymbolInfoInteger(s,SYMBOL_DIGITS);
            long flags=SymbolInfoInteger(s,SYMBOL_ORDER_MODE);
            double spreadVal=ok ? 200*(tick.ask-tick.bid)/(tick.ask+tick.bid) : 999;
            string spread=ok ? DoubleToString(spreadVal,6) : "";
            double notional=ok ? lot*contract*tick.ask : 0;
            double riskAtHalfPct=ok ? notional*0.005 : 0;
            bool fullTrade=SymbolInfoInteger(s,SYMBOL_TRADE_MODE)==SYMBOL_TRADE_MODE_FULL;
            if(ok)
            {
                valid++;
                if(fullTrade && spreadVal<=0.15) tight++;
                if(fullTrade && spreadVal<=0.15 && riskAtHalfPct<=5.0 && SymbolInfoString(s,SYMBOL_CURRENCY_PROFIT)=="USD") microRisk++;
            }
            FileWrite(handle,s,SymbolInfoString(s,SYMBOL_PATH),SymbolInfoString(s,SYMBOL_DESCRIPTION),
                      ok ? TimeToString(tick.time,TIME_DATE|TIME_SECONDS) : "",
                      tick.bid,tick.ask,spread,tickSize,digits,lot,SymbolInfoDouble(s,SYMBOL_VOLUME_STEP),
                      contract,SymbolInfoString(s,SYMBOL_CURRENCY_PROFIT),
                      ok ? DoubleToString(notional,4) : "",
                      ok ? DoubleToString(riskAtHalfPct,4) : "",
                      SymbolInfoInteger(s,SYMBOL_TRADE_STOPS_LEVEL),
                      EnumToString((ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(s,SYMBOL_TRADE_MODE)),
                      (flags & SYMBOL_ORDER_SL)!=0,(flags & SYMBOL_ORDER_TP)!=0);
        }
        FileClose(handle);
    }
    // Restore subscriptions that were not present before the scan.
    for(int i=0;i<count;i++)
        if(added[i]) SymbolSelect(names[i],false);
    if(handle==INVALID_HANDLE) Alert("Structura: cannot create CSV.");
    else Alert(StringFormat("Structura (%s): %d symbols, %d live, %d <=0.15%% spread, %d fit $5 risk. MQL5/Files/%s",
                            server,count,valid,tight,microRisk,file));
}
