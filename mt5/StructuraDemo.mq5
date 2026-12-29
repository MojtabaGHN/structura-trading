#property strict
#property version "1.00"
#include "StructuraAccount.mqh"
#define MAGIC 7120335588
string token,ack="null";
string pairs[2]={"BTCUSD","ETHUSD"};
string brokerPairs[2];

bool Demo()
{
    string server=AccountInfoString(ACCOUNT_SERVER);
    StringToLower(server);
    return server=="wmmarkets-demo" && AccountInfoInteger(ACCOUNT_LOGIN)==STRUCTURA_LOGIN &&
        AccountInfoInteger(ACCOUNT_TRADE_MODE)==ACCOUNT_TRADE_MODE_DEMO &&
        AccountInfoInteger(ACCOUNT_MARGIN_MODE)==ACCOUNT_MARGIN_MODE_RETAIL_HEDGING &&
        AccountInfoString(ACCOUNT_CURRENCY)=="USD" && TerminalInfoInteger(TERMINAL_CONNECTED);
}

bool Enabled()
{
    return Demo() && TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) && MQLInfoInteger(MQL_TRADE_ALLOWED)
        && AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) && AccountInfoInteger(ACCOUNT_TRADE_EXPERT);
}

int OnInit()
{
    if(!Demo()) { Print("Structura: only WMMarkets demo is supported."); return INIT_FAILED; }
    int f=FileOpen("StructuraDemo.key",FILE_READ|FILE_TXT|FILE_ANSI);
    if(f==INVALID_HANDLE) return INIT_FAILED;
    token=FileReadString(f);
    FileClose(f);
    if(StringLen(token)<32) return INIT_FAILED;
    // Keep bridge identifiers stable across WM demo account types.
    for(int i=0;i<2;i++)
    {
        brokerPairs[i]=pairs[i];
        if(!SymbolSelect(brokerPairs[i],true))
        {
            brokerPairs[i]=pairs[i]+"@";
            if(!SymbolSelect(brokerPairs[i],true)) Print("Structura: missing ",pairs[i]);
        }
    }
    return EventSetTimer(2)?INIT_SUCCEEDED:INIT_FAILED;
}

void OnDeinit(const int reason) { EventKillTimer(); }

bool Quote(string symbol,MqlTick &q)
{
    return SymbolInfoTick(symbol,q) && q.ask>=q.bid && q.bid>0 &&
        MathAbs(TimeTradeServer()-q.time)<=12 && SymbolIsSynchronized(symbol);
}

void Append(string &list,string row)
{
    if(StringLen(list)>0) list+=",";
    list+=row;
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
    string quotes="",positions="";
    for(int i=0;i<2;i++)
    {
        string s=brokerPairs[i];
        MqlTick q={};
        if(!Quote(s,q)) continue;
        Append(quotes,StringFormat("{\"symbol\":\"%s\",\"bid\":%.8f,\"ask\":%.8f,\"lot\":%.8f,\"step\":%.8f,\"contract\":%.8f}",
            pairs[i],q.bid,q.ask,SymbolInfoDouble(s,SYMBOL_VOLUME_MIN),SymbolInfoDouble(s,SYMBOL_VOLUME_STEP),
            SymbolInfoDouble(s,SYMBOL_TRADE_CONTRACT_SIZE)));
    }
    for(int i=0;i<PositionsTotal();i++)
    {
        ulong t=PositionGetTicket(i);
        if(t==0) continue;
        string s=PositionGetString(POSITION_SYMBOL);
        for(int j=0;j<2;j++) if(s==brokerPairs[j]) s=pairs[j];
        StringReplace(s,"\\","_");
        StringReplace(s,"\"","_");
        Append(positions,StringFormat("{\"positionID\":\"%I64u\",\"ticket\":\"%I64u\",\"symbol\":\"%s\",\"buy\":%s,\"lots\":%.8f,\"price\":%.8f,\"pnl\":%.2f,\"sl\":%.8f,\"tp\":%.8f}",
            (ulong)PositionGetInteger(POSITION_IDENTIFIER),t,s,PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY?"true":"false",PositionGetDouble(POSITION_VOLUME),
            PositionGetDouble(POSITION_PRICE_OPEN),PositionGetDouble(POSITION_PROFIT),PositionGetDouble(POSITION_SL),PositionGetDouble(POSITION_TP)));
    }
    return StringFormat("{\"server\":\"wmmarkets-demo\",\"login\":%I64d,\"currency\":\"USD\",\"balance\":%.2f,\"equity\":%.2f,\"enabled\":%s,\"quotes\":[%s],\"positions\":[%s],\"deals\":[%s],\"ack\":%s}",
        (long)STRUCTURA_LOGIN,AccountInfoDouble(ACCOUNT_BALANCE),AccountInfoDouble(ACCOUNT_EQUITY),Enabled()?"true":"false",quotes,positions,Deals(),ack);
}

void Result(string id,string status,uint code,ulong ticket=0)
{
    ack=StringFormat("{\"id\":\"%s\",\"status\":\"%s\",\"code\":%u,\"ticket\":\"%I64u\"}",id,status,code,ticket);
    Print("Structura demo ",ack);
}

void Execute(string command)
{
    string fields[];
    if(StringSplit(command,'|',fields)!=8) return;
    string id=fields[0],s=fields[1];
    if(StringLen(id)!=16 || (s!="BTCUSD" && s!="ETHUSD")) return;
    s=brokerPairs[s=="BTCUSD" ? 0 : 1];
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
    double px=buy?q.ask:q.bid;
    double point=SymbolInfoDouble(s,SYMBOL_POINT);
    double tick=SymbolInfoDouble(s,SYMBOL_TRADE_TICK_SIZE);
    double step=SymbolInfoDouble(s,SYMBOL_VOLUME_STEP);
    double minLot=SymbolInfoDouble(s,SYMBOL_VOLUME_MIN);
    if(tick<=0 || point<=0 || step<=0 || minLot<=0 || SymbolInfoInteger(s,SYMBOL_TRADE_MODE)!=SYMBOL_TRADE_MODE_FULL) return;
    stop=MathRound(stop/tick)*tick;
    target=MathRound(target/tick)*tick;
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
