#property strict
#property version "1.00"

// This script reads quotes on demo accounts only. No trading or network imports.
bool Demo()
{
    return TerminalInfoInteger(TERMINAL_CONNECTED) &&
           AccountInfoInteger(ACCOUNT_TRADE_MODE)==ACCOUNT_TRADE_MODE_DEMO;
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
        string label=SymbolInfoString(symbol,SYMBOL_PATH)+" "+SymbolInfoString(symbol,SYMBOL_DESCRIPTION);
        StringToLower(label);
        if(StringFind(label,"crypto")<0 && StringFind(label,"coin")<0 &&
           StringFind(label,"ethereum")<0 && StringFind(label,"ripple")<0)
            continue;
        ArrayResize(names,count+1);
        ArrayResize(added,count+1);
        names[count]=symbol;
        added[count]=!SymbolInfoInteger(symbol,SYMBOL_SELECT) && SymbolSelect(symbol,true);
        count++;
    }
    if(count==0)
    {
        Alert("Structura: no crypto symbols detected on this demo server.");
        return;
    }
    string file="StructuraScan-"+IntegerToString((long)TimeLocal())+".csv";
    int handle=FileOpen(file,FILE_CSV|FILE_WRITE|FILE_ANSI,',',CP_UTF8);
    int valid=0;
    if(handle!=INVALID_HANDLE)
    {
        FileWrite(handle,"symbol","description","quote_time","bid","ask","spread_pct","min_lot","lot_step",
                  "contract_size","quote_currency","min_notional_quote","stop_distance_points","trade_mode","sl","tp");
        for(int wait=0;wait<30 && !IsStopped() && Demo();wait++)
            Sleep(100);
        for(int i=0;i<count && !IsStopped() && Demo();i++)
        {
            string s=names[i];
            MqlTick tick={};
            bool ok=SymbolInfoTick(s,tick) && tick.bid>0 && tick.ask>=tick.bid && tick.time>0;
            double lot=SymbolInfoDouble(s,SYMBOL_VOLUME_MIN);
            double contract=SymbolInfoDouble(s,SYMBOL_TRADE_CONTRACT_SIZE);
            long flags=SymbolInfoInteger(s,SYMBOL_ORDER_MODE);
            string spread=ok ? DoubleToString(200*(tick.ask-tick.bid)/(tick.ask+tick.bid),6) : "";
            if(ok) valid++;
            FileWrite(handle,s,SymbolInfoString(s,SYMBOL_DESCRIPTION),
                      ok ? TimeToString(tick.time,TIME_DATE|TIME_SECONDS) : "",
                      tick.bid,tick.ask,spread,lot,SymbolInfoDouble(s,SYMBOL_VOLUME_STEP),
                      contract,SymbolInfoString(s,SYMBOL_CURRENCY_PROFIT),
                      ok ? DoubleToString(lot*contract*tick.ask,4) : "",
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
    else Alert(StringFormat("Structura: %d symbols, %d quotes. MQL5/Files/%s",count,valid,file));
}
