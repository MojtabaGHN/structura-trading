#property strict
#property version "2.00"
#include "StructuraAccount.mqh"
#define MAGIC 7120335588
#define MAX_WATCH 160

string token,ack="null";
string brokerPairs[];
int pairCount=0;

string NormalizedServer()
{
    string server=AccountInfoString(ACCOUNT_SERVER);
    StringToLower(server);
    return server;
}

bool AllowedDemoServer(string server)
{
    string configured=STRUCTURA_SERVER;
    StringToLower(configured);
    if(StringLen(configured)>0) return server==configured;
    if(server=="wmmarkets-demo") return true;
    return StringFind(server,"vittaverse")>=0 && StringFind(server,"demo")>=0;
}

bool Demo()
{
    string server=NormalizedServer();
    return AllowedDemoServer(server) &&
        AccountInfoInteger(ACCOUNT_LOGIN)==STRUCTURA_LOGIN &&
        AccountInfoInteger(ACCOUNT_TRADE_MODE)==ACCOUNT_TRADE_MODE_DEMO &&
        AccountInfoInteger(ACCOUNT_MARGIN_MODE)==ACCOUNT_MARGIN_MODE_RETAIL_HEDGING &&
        AccountInfoString(ACCOUNT_CURRENCY)=="USD" &&
        TerminalInfoInteger(TERMINAL_CONNECTED);
}

bool Enabled()
{
    return Demo() && TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) && MQLInfoInteger(MQL_TRADE_ALLOWED)
        && AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) && AccountInfoInteger(ACCOUNT_TRADE_EXPERT);
}

bool ShouldWatchSymbol(string symbol)
{
    if(SymbolInfoInteger(symbol,SYMBOL_TRADE_MODE)!=SYMBOL_TRADE_MODE_FULL) return false;
    if(SymbolInfoString(symbol,SYMBOL_CURRENCY_PROFIT)!="USD") return false;
    string label=SymbolInfoString(symbol,SYMBOL_PATH)+" "+SymbolInfoString(symbol,SYMBOL_DESCRIPTION)+" "+symbol;
    StringToLower(label);
    if(StringFind(label,"crypto")>=0 || StringFind(label,"coin")>=0) return true;
    string allow[42]={
        "btcusd","ethusd","solusd","xrpusd","adausd","dogusd","dogeusd","bnbusd",
        "trxusd","avaxusd","lnkusd","linkusd","ltcusd","bchusd","dotusd","uniusd",
        "aaveusd","suiusd","xlmusd","hbarusd","nearusd","shibusd","pepeusd","tonusd",
        "aptusd","arbusd","opusd","taousd","injusd","atomusd","filusd","ldousd",
        "xauusd","xagusd","eurusd","gbpusd","audusd","nzdusd","usdjpy","usdchf","usdcad","xautusd"
    };
    for(int i=0;i<ArraySize(allow);i++)
        if(StringFind(label,allow[i])>=0) return true;
    return false;
}

void LoadSymbols()
{
    pairCount=0;
    ArrayResize(brokerPairs,0);
    int total=SymbolsTotal(false);
    for(int i=0;i<total && pairCount<MAX_WATCH;i++)
    {
        string s=SymbolName(i,false);
        if(StringFind(s,"\"")>=0 || StringFind(s,"\\")>=0 || StringFind(s,"|")>=0) continue;
        if(!ShouldWatchSymbol(s)) continue;
        if(!SymbolSelect(s,true)) continue;
        ArrayResize(brokerPairs,pairCount+1);
        brokerPairs[pairCount++]=s;
    }
    if(pairCount==0)
    {
        string fallback[2]={"BTCUSD","ETHUSD"};
        for(int i=0;i<2;i++)
        {
            string s=fallback[i];
            if(!SymbolSelect(s,true)) s=fallback[i]+"@";
            if(SymbolSelect(s,true))
            {
                ArrayResize(brokerPairs,pairCount+1);
                brokerPairs[pairCount++]=s;
            }
        }
    }
    Print("Structura: watching ",pairCount," symbols on ",NormalizedServer());
}

int OnInit()
{
    if(!Demo()) { Print("Structura: unsupported or non-demo account (",NormalizedServer(),")."); return INIT_FAILED; }
    int f=FileOpen("StructuraDemo.key",FILE_READ|FILE_TXT|FILE_ANSI);
    if(f==INVALID_HANDLE) return INIT_FAILED;
    token=FileReadString(f);
    FileClose(f);
    if(StringLen(token)<32) return INIT_FAILED;
    LoadSymbols();
    return EventSetTimer(2)?INIT_SUCCEEDED:INIT_FAILED;
}

void OnDeinit(const int reason) { EventKillTimer(); }

bool Quote(string symbol,MqlTick &q)
{
    return SymbolInfoTick(symbol,q) && q.ask>=q.bid && q.bid>0 &&
        MathAbs(TimeTradeServer()-q.time)<=20 && SymbolIsSynchronized(symbol);
}

void Append(string &list,string row)
{
    if(StringLen(list)>0) list+=",";
    list+=row;
}

string JsonSafe(string s)
{
    StringReplace(s,"\\","_");
    StringReplace(s,"\"","_");
    return s;
}

// Exit deals can carry broker comments. Match by position identifier instead.
string Deals()
{
    string rows="",ids[];
    ulong positions[];
    int n=0;
    if(!HistorySelect(0,TimeCurrent()+60)) return "";
    for(int i=0;i<HistoryDealsTotal();i++)
    {
        ulong ticket=HistoryDealGetTicket(i);
        if(ticket==0) continue;
        ulong pos=HistoryDealGetInteger(ticket,DEAL_POSITION_ID);
        if(pos==0) continue;
        bool entry=HistoryDealGetInteger(ticket,DEAL_ENTRY)==DEAL_ENTRY_IN;
        string id="";
        if(entry)
        {
            if(HistoryDealGetInteger(ticket,DEAL_MAGIC)!=MAGIC) continue;
            string note=HistoryDealGetString(ticket,DEAL_COMMENT);
            if(StringFind(note,"ST:")!=0 || StringLen(note)!=19) continue;
            id=StringSubstr(note,3);
            ArrayResize(ids,n+1);
            ArrayResize(positions,n+1);
            ids[n]=id;
            positions[n++]=pos;
        }
        else
            for(int j=n-1;j>=0;j--)
                if(positions[j]==pos) { id=ids[j]; break; }
        if(id=="") continue;
        double net=HistoryDealGetDouble(ticket,DEAL_PROFIT)+HistoryDealGetDouble(ticket,DEAL_SWAP)
            +HistoryDealGetDouble(ticket,DEAL_COMMISSION)+HistoryDealGetDouble(ticket,DEAL_FEE);
        long reason=HistoryDealGetInteger(ticket,DEAL_REASON);
        string exitKind=reason==DEAL_REASON_TP ? "target" : reason==DEAL_REASON_SL ? "stop" :
            reason==DEAL_REASON_SO ? "stopout" :
            (reason==DEAL_REASON_CLIENT || reason==DEAL_REASON_MOBILE || reason==DEAL_REASON_WEB) ? "manual" : "other";
        long utcMs=HistoryDealGetInteger(ticket,DEAL_TIME_MSC)-1000*(long)MathRound((TimeTradeServer()-TimeGMT())/60.0)*60;
        Append(rows,StringFormat("{\"id\":\"%s\",\"entry\":%s,\"ticket\":\"%I64u\",\"lots\":%.8f,\"price\":%.8f,\"pnl\":%.4f,\"positionID\":\"%I64u\",\"reason\":\"%s\",\"at\":%I64d,\"gross\":%.4f,\"commission\":%.4f,\"swap\":%.4f,\"fee\":%.4f,\"contract\":%.8f}",
            id,entry?"true":"false",ticket,HistoryDealGetDouble(ticket,DEAL_VOLUME),HistoryDealGetDouble(ticket,DEAL_PRICE),net,
            pos,exitKind,utcMs,HistoryDealGetDouble(ticket,DEAL_PROFIT),HistoryDealGetDouble(ticket,DEAL_COMMISSION),
            HistoryDealGetDouble(ticket,DEAL_SWAP),HistoryDealGetDouble(ticket,DEAL_FEE),
            SymbolInfoDouble(HistoryDealGetString(ticket,DEAL_SYMBOL),SYMBOL_TRADE_CONTRACT_SIZE)));
    }
    return rows;
}

string Snapshot()
{
    if(pairCount==0) LoadSymbols();
    string quotes="",positions="";
    for(int i=0;i<pairCount;i++)
    {
        string s=brokerPairs[i];
        MqlTick q={};
        if(!Quote(s,q)) continue;
        double tick=SymbolInfoDouble(s,SYMBOL_TRADE_TICK_SIZE);
        double point=SymbolInfoDouble(s,SYMBOL_POINT);
        int digits=(int)SymbolInfoInteger(s,SYMBOL_DIGITS);
        double stops=SymbolInfoInteger(s,SYMBOL_TRADE_STOPS_LEVEL)*point;
        Append(quotes,StringFormat("{\"symbol\":\"%s\",\"bid\":%.8f,\"ask\":%.8f,\"lot\":%.8f,\"step\":%.8f,\"contract\":%.8f,\"tick\":%.8f,\"digits\":%d,\"stops\":%.8f}",
            JsonSafe(s),q.bid,q.ask,SymbolInfoDouble(s,SYMBOL_VOLUME_MIN),SymbolInfoDouble(s,SYMBOL_VOLUME_STEP),
            SymbolInfoDouble(s,SYMBOL_TRADE_CONTRACT_SIZE),tick,digits,stops));
    }
    for(int i=0;i<PositionsTotal();i++)
    {
        ulong t=PositionGetTicket(i);
        if(t==0) continue;
        string s=JsonSafe(PositionGetString(POSITION_SYMBOL));
        Append(positions,StringFormat("{\"positionID\":\"%I64u\",\"ticket\":\"%I64u\",\"symbol\":\"%s\",\"buy\":%s,\"lots\":%.8f,\"price\":%.8f,\"pnl\":%.2f,\"sl\":%.8f,\"tp\":%.8f}",
            (ulong)PositionGetInteger(POSITION_IDENTIFIER),t,s,PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY?"true":"false",PositionGetDouble(POSITION_VOLUME),
            PositionGetDouble(POSITION_PRICE_OPEN),PositionGetDouble(POSITION_PROFIT),PositionGetDouble(POSITION_SL),PositionGetDouble(POSITION_TP)));
    }
    return StringFormat("{\"server\":\"%s\",\"login\":%I64d,\"currency\":\"USD\",\"balance\":%.2f,\"equity\":%.2f,\"enabled\":%s,\"quotes\":[%s],\"positions\":[%s],\"deals\":[%s],\"ack\":%s}",
        JsonSafe(NormalizedServer()),(long)STRUCTURA_LOGIN,AccountInfoDouble(ACCOUNT_BALANCE),AccountInfoDouble(ACCOUNT_EQUITY),Enabled()?"true":"false",quotes,positions,Deals(),ack);
}

void Result(string id,string status,uint code,ulong ticket=0)
{
    ack=StringFormat("{\"id\":\"%s\",\"status\":\"%s\",\"code\":%u,\"ticket\":\"%I64u\"}",id,status,code,ticket);
    Print("Structura demo ",ack);
}

bool IsWatchedSymbol(string s)
{
    for(int i=0;i<pairCount;i++)
        if(brokerPairs[i]==s) return true;
    return false;
}

void Execute(string command)
{
    string fields[];
    if(StringSplit(command,'|',fields)!=8) return;
    string id=fields[0],s=fields[1];
    if(StringLen(id)!=16 || StringLen(s)<3 || StringLen(s)>24) return;
    if(!IsWatchedSymbol(s))
    {
        if(!SymbolSelect(s,true) || !ShouldWatchSymbol(s)) return;
    }
    bool buy=fields[2]=="B";
    double stop=StringToDouble(fields[3]),target=StringToDouble(fields[4]);
    double risk=StringToDouble(fields[5]),cap=StringToDouble(fields[6]);
    long expires=StringToInteger(fields[7]);
    Result(id,"rejected",1);
    if(!Enabled() || (!buy && fields[2]!="S") || risk<=0 || risk>50 ||
        stop<=0 || target<=0 || cap<=0 || expires<TimeGMT() || expires>TimeGMT()+20 ||
        PositionSelect(s) || GlobalVariableCheck("Structura."+id)) return;
    MqlTick q={};
    if(!Quote(s,q) || 200*(q.ask-q.bid)/(q.ask+q.bid)>0.15) { Result(id,"rejected",2); return; }
    int digits=(int)SymbolInfoInteger(s,SYMBOL_DIGITS);
    double px=NormalizeDouble(buy?q.ask:q.bid,digits);
    double point=SymbolInfoDouble(s,SYMBOL_POINT);
    double tick=SymbolInfoDouble(s,SYMBOL_TRADE_TICK_SIZE);
    double step=SymbolInfoDouble(s,SYMBOL_VOLUME_STEP);
    double minLot=SymbolInfoDouble(s,SYMBOL_VOLUME_MIN);
    if(tick<=0 || point<=0 || step<=0 || minLot<=0 || SymbolInfoInteger(s,SYMBOL_TRADE_MODE)!=SYMBOL_TRADE_MODE_FULL) return;
    stop=NormalizeDouble(MathRound(stop/tick)*tick,digits);
    target=NormalizeDouble(MathRound(target/tick)*tick,digits);
    double gap=SymbolInfoInteger(s,SYMBOL_TRADE_STOPS_LEVEL)*point;
    if(MathAbs(cap/px-1)>0.001 || (buy ? (px>cap || stop>=q.bid-gap || target<=MathMax(q.bid+gap,cap)) :
        (px<cap || stop<=q.ask+gap || target>=MathMin(q.ask-gap,cap)))) { Result(id,"rejected",3); return; }
    MqlTradeRequest req={};
    req.type=buy?ORDER_TYPE_BUY:ORDER_TYPE_SELL;
    double loss=0;
    if(!OrderCalcProfit(req.type,s,minLot,cap,stop,loss) || loss>=0) return;
    double lots=NormalizeDouble(MathFloor(risk*minLot/(-loss)/step)*step,8);
    if(lots<minLot || lots>SymbolInfoDouble(s,SYMBOL_VOLUME_MAX) ||
        !OrderCalcProfit(req.type,s,lots,cap,stop,loss) || -loss>risk+0.000001) { Result(id,"rejected",4); return; }
    req.action=TRADE_ACTION_DEAL;
    req.symbol=s;
    req.volume=lots;
    req.price=px;
    req.deviation=(ulong)MathFloor(MathAbs(cap-px)/point);
    req.sl=stop;
    req.tp=target;
    req.magic=MAGIC;
    req.comment="ST:"+id;
    long mode=SymbolInfoInteger(s,SYMBOL_FILLING_MODE);
    if((mode & SYMBOL_FILLING_FOK)!=0) req.type_filling=ORDER_FILLING_FOK;
    else if((mode & SYMBOL_FILLING_IOC)!=0) req.type_filling=ORDER_FILLING_IOC;
    else if(SymbolInfoInteger(s,SYMBOL_TRADE_EXEMODE)==SYMBOL_TRADE_EXECUTION_MARKET) return;
    else req.type_filling=ORDER_FILLING_RETURN;
    MqlTradeCheckResult check={};
    if(!OrderCheck(req,check)) { Result(id,"rejected",check.retcode); return; }
    if(!Enabled() || expires<TimeGMT() || PositionSelect(s)) return;
    if(!GlobalVariableSet("Structura."+id,TimeLocal())) return;
    GlobalVariablesFlush();
    MqlTradeResult result={};
    bool sent=OrderSend(req,result);
    bool filled=sent && (result.retcode==TRADE_RETCODE_DONE || result.retcode==TRADE_RETCODE_DONE_PARTIAL) && result.deal!=0;
    Result(id,filled?"filled":"unknown",result.retcode,result.deal);
}

void OnTimer()
{
    if(!Demo()) return;
    char body[],reply[];
    string headers;
    int n=StringToCharArray(Snapshot(),body,0,WHOLE_ARRAY,CP_UTF8);
    ArrayResize(body,n-1);
    int code=WebRequest("POST","http://127.0.0.1:18765/demo",
        "Authorization: Bearer "+token+"\r\nContent-Type: application/json\r\n",1800,body,reply,headers);
    if(code!=200)
    {
        static datetime last=0;
        if(TimeLocal()-last>30) { Print("Structura bridge: ",code," error ",GetLastError()); last=TimeLocal(); }
        return;
    }
    ack="null";
    string command=CharArrayToString(reply,0,WHOLE_ARRAY,CP_UTF8);
    if(command!="-") Execute(command);
}
