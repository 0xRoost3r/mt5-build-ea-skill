//+------------------------------------------------------------------+
//|                                                  ea_template.mq5 |
//|   XAUUSD Exness-First Production EA Skeleton + HUB + 1h Warnings |
//+------------------------------------------------------------------+
#property copyright "MT5 Build EA Skill"
#property version   "1.10"
#property strict

#include <Trade\Trade.mqh>

//--- 1. Core Strategy & Risk
input group "=== 1. Strategy & Risk ==="
input ulong  InpMagicNumber    = 20261230; // Magic Number
input double InpLotSize        = 0.01;     // Base Lot Size
input double InpStopLossPips   = 50.0;     // Stop Loss (Pips, 1 pip = $0.10 on XAUUSD)
input double InpTakeProfitPips = 100.0;    // Take Profit (Pips, 1 pip = $0.10 on XAUUSD)
input int    InpMaxPositions   = 1;        // Max Simultaneous Open Positions

//--- 2. Execution & Spread Safety
input group "=== 2. Execution & Spread Safety ==="
input double InpMaxSpreadPips  = 5.0;      // Max Allowed Spread (Pips)
input int    InpSlippagePts    = 30;       // Max Slippage (Points)

//--- 3. Market Close & Economic Calendar Warnings (1 Hour Ahead)
input group "=== 3. Market Close & High-Impact News Warnings ==="
input bool   InpWarnMarketClose    = true;  // Enable Market Close Warning
input int    InpMarketCloseWarnMin = 60;    // Warn Minutes Before Market Close
input bool   InpWarnHighNews       = true;  // Enable High-Impact News Warning
input int    InpNewsWarnMin        = 60;    // Warn Minutes Before High-Impact News
input string InpNewsCurrency       = "USD"; // Economic Calendar Currency Filter
input bool   InpEnablePopupAlert   = false; // Also Send MT5 Popup Alert() (Live/Demo)

//--- 4. On-Chart HUB (HUD)
input group "=== 4. On-Chart HUB (HUD) ==="
input bool             InpShowHub   = true;             // Show On-Chart HUB Panel
input ENUM_BASE_CORNER InpHubCorner = CORNER_LEFT_UPPER;// HUB Corner
input int              InpHubX      = 14;               // HUB X Offset (px)
input int              InpHubY      = 24;               // HUB Y Offset (px)

//--- 5. Diagnostics
input group "=== 5. Diagnostics ==="
input bool   InpDebugLog       = true;     // Enable Structured Debug Logging

//--- Stateless Latest-Position Snapshot (survives TF switch & MT5 restart)
struct LatestPositionInfo
{
   bool     found;
   ulong    ticket;
   long     type;
   double   volume;
   double   openPrice;
   datetime openTime;
   long     openTimeMsc;
};

//--- Globals
CTrade   g_trade;
datetime g_lastBarTime       = 0;
datetime g_lastOrderTime     = 0;
datetime g_lastSkipLog       = 0;
double   g_pipSize           = 0.10;
string   g_hubPrefix         = "";
string   g_statusText        = "READY";
ulong    g_lastHubMs         = 0;

//--- Warning State
bool     g_mktCloseWarn      = false;
int      g_mktCloseMinLeft   = -1;
datetime g_lastMktWarnLog    = 0;

bool     g_newsWarn          = false;
int      g_newsMinLeft       = -1;
string   g_newsTitle         = "";
datetime g_lastNewsCheck     = 0;
datetime g_lastNewsWarnLog   = 0;

//+------------------------------------------------------------------+
//| Helpers: Exness XAUUSD Broker-Safe Utilities                     |
//+------------------------------------------------------------------+
double GetPipSize()
{
   if(_Digits == 3) return _Point * 100.0;
   if(_Digits == 2) return _Point * 10.0;
   if(_Digits == 5) return _Point * 10.0;
   return _Point;
}

ENUM_ORDER_TYPE_FILLING DetectFillingMode()
{
   long filling = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((filling & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      return ORDER_FILLING_FOK;
   if((filling & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
      return ORDER_FILLING_IOC;
   return ORDER_FILLING_RETURN;
}

double NormPrice(double price)
{
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize > 0.0)
      return NormalizeDouble(MathRound(price / tickSize) * tickSize, _Digits);
   return NormalizeDouble(price, _Digits);
}

int GetVolumeDigits(double stepLot)
{
   int digits = 0;
   double scaled = stepLot;
   while(digits < 8 && MathAbs(scaled - MathRound(scaled)) > 1e-9)
   {
      scaled *= 10.0;
      digits++;
   }
   return digits;
}

double NormalizeVolume(double lots, double capLot = DBL_MAX, bool useRound = false)
{
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(minLot <= 0.0)  minLot  = 0.01;
   if(stepLot <= 0.0) stepLot = minLot;
   if(maxLot <= 0.0)  maxLot  = 100.0;

   int volDigits = GetVolumeDigits(stepLot);
   double upper  = MathMin(maxLot, capLot);
   if(upper < minLot) upper = minLot;

   if(lots <= minLot) return NormalizeDouble(minLot, volDigits);
   if(lots >= upper)  lots = upper;

   double steps        = (lots - minLot) / stepLot;
   double alignedSteps = useRound ? MathRound(steps) : MathFloor(steps + 1e-12);
   double res          = minLot + alignedSteps * stepLot;

   res = MathMax(minLot, MathMin(upper, res));
   return NormalizeDouble(res, volDigits);
}

double GetCurrentSpreadPips()
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return 9999.0;
   return (tick.ask - tick.bid) / g_pipSize;
}

bool HasEnoughMargin(ENUM_ORDER_TYPE orderType, double lots, double price)
{
   double marginRequired = 0.0;
   if(!OrderCalcMargin(orderType, _Symbol, lots, price, marginRequired))
      return false;
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   return (freeMargin > marginRequired * 1.10);
}

void GetPositionStats(int &count, double &totalLots, double &floatingPnL)
{
   count       = 0;
   totalLots   = 0.0;
   floatingPnL = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         PositionGetInteger(POSITION_MAGIC) == (long)InpMagicNumber)
      {
         count++;
         totalLots   += PositionGetDouble(POSITION_VOLUME);
         floatingPnL += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      }
   }
}

int CountOpenPositions()
{
   int c = 0; double l = 0.0, p = 0.0;
   GetPositionStats(c, l, p);
   return c;
}

//+------------------------------------------------------------------+
//| Mandatory Stateless Recovery: Detect Latest Open Position        |
//+------------------------------------------------------------------+
bool GetLatestPositionInfo(LatestPositionInfo &info, long filterType = -1)
{
   info.found       = false;
   info.ticket      = 0;
   info.type        = -1;
   info.volume      = 0.0;
   info.openPrice   = 0.0;
   info.openTime    = 0;
   info.openTimeMsc = 0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagicNumber) continue;

      long posType = PositionGetInteger(POSITION_TYPE);
      if(filterType >= 0 && posType != filterType) continue;

      long tMsc = PositionGetInteger(POSITION_TIME_MSC);
      if(!info.found || tMsc > info.openTimeMsc || (tMsc == info.openTimeMsc && ticket > info.ticket))
      {
         info.found       = true;
         info.ticket      = ticket;
         info.type        = posType;
         info.volume      = PositionGetDouble(POSITION_VOLUME);
         info.openPrice   = PositionGetDouble(POSITION_PRICE_OPEN);
         info.openTime    = (datetime)PositionGetInteger(POSITION_TIME);
         info.openTimeMsc = tMsc;
      }
   }
   return info.found;
}

void SyncStateFromBroker()
{
   LatestPositionInfo latest;
   if(GetLatestPositionInfo(latest))
   {
      g_lastOrderTime = latest.openTime;
      g_statusText    = "RUNNING";
      if(InpDebugLog)
      {
         PrintFormat("[EA_SYNC] Recovered latest position: ticket=%I64u type=%s vol=%.4f openPrice=%.*f openTime=%s",
                     latest.ticket,
                     (latest.type == POSITION_TYPE_BUY ? "BUY" : "SELL"),
                     latest.volume, _Digits, latest.openPrice,
                     TimeToString(latest.openTime, TIME_DATE | TIME_SECONDS));
      }
   }
}

bool IsNewBar()
{
   datetime barTime = iTime(_Symbol, _Period, 0);
   if(barTime == 0 || barTime == g_lastBarTime) return false;
   g_lastBarTime = barTime;
   return true;
}

void LogSkipThrottled(const string reason)
{
   g_statusText = reason;
   if(!InpDebugLog) return;
   datetime barTime = iTime(_Symbol, _Period, 0);
   if(barTime == g_lastSkipLog) return;
   g_lastSkipLog = barTime;
   PrintFormat("[EA_SKIP] symbol=%s reason=%s spreadPips=%.2f openPos=%d",
               _Symbol, reason, GetCurrentSpreadPips(), CountOpenPositions());
}

//+------------------------------------------------------------------+
//| 1-Hour Advance Warnings: Market Close & High-Impact News         |
//+------------------------------------------------------------------+
void CheckMarketCloseWarning()
{
   g_mktCloseWarn    = false;
   g_mktCloseMinLeft = -1;
   if(!InpWarnMarketClose || InpMarketCloseWarnMin <= 0) return;

   datetime now = TimeTradeServer();
   MqlDateTime dt;
   TimeToStruct(now, dt);
   int secOfDay = dt.hour * 3600 + dt.min * 60 + dt.sec;

   datetime sFrom = 0, sTo = 0;
   int minRemainingSec = INT_MAX;

   for(uint idx = 0; idx < 10; idx++)
   {
      if(!SymbolInfoSessionTrade(_Symbol, (ENUM_DAY_OF_WEEK)dt.day_of_week, idx, sFrom, sTo))
         break;

      int fromSec = (int)(sFrom % 86400);
      int toSec   = (int)(sTo % 86400);
      if(toSec == 0 && sTo > 0) toSec = 86400;

      if(secOfDay >= fromSec && secOfDay < toSec)
      {
         // If session ends at midnight (86400) and tomorrow opens at 00:00, it is continuous (not a real close)
         if(toSec == 86400)
         {
            ENUM_DAY_OF_WEEK nextDay = (ENUM_DAY_OF_WEEK)((dt.day_of_week + 1) % 7);
            datetime nFrom = 0, nTo = 0;
            if(SymbolInfoSessionTrade(_Symbol, nextDay, 0, nFrom, nTo) && (int)(nFrom % 86400) == 0)
               continue;
         }
         int rem = toSec - secOfDay;
         if(rem < minRemainingSec) minRemainingSec = rem;
      }
   }

   if(minRemainingSec < INT_MAX && minRemainingSec <= InpMarketCloseWarnMin * 60)
   {
      g_mktCloseWarn    = true;
      g_mktCloseMinLeft = (int)MathCeil(minRemainingSec / 60.0);

      if((now - g_lastMktWarnLog) >= 900)
      {
         g_lastMktWarnLog = now;
         string msg = StringFormat("[EA_WARN] MARKET_CLOSE_SOON symbol=%s minsLeft=%d", _Symbol, g_mktCloseMinLeft);
         Print(msg);
         if(InpEnablePopupAlert && !MQLInfoInteger(MQL_TESTER)) Alert(msg);
      }
   }
}

void CheckHighImpactNewsWarning()
{
   if(!InpWarnHighNews || InpNewsWarnMin <= 0)
   {
      g_newsWarn    = false;
      g_newsMinLeft = -1;
      g_newsTitle   = "";
      return;
   }

   // Calendar DB is not populated in Strategy Tester
   if(MQLInfoInteger(MQL_TESTER))
   {
      g_newsWarn    = false;
      g_newsMinLeft = -1;
      g_newsTitle   = "N/A (Tester)";
      return;
   }

   datetime now = TimeTradeServer();
   if(g_lastNewsCheck > 0 && (now - g_lastNewsCheck) < 60) return;
   g_lastNewsCheck = now;

   g_newsWarn    = false;
   g_newsMinLeft = -1;
   g_newsTitle   = "";

   MqlCalendarValue values[];
   datetime toTime = now + InpNewsWarnMin * 60;
   ResetLastError();
   int count = CalendarValueHistory(values, now, toTime, NULL, InpNewsCurrency);
   if(count <= 0) return;

   int nearestSec = INT_MAX;
   string nearestName = "";

   for(int i = 0; i < count; i++)
   {
      MqlCalendarEvent ev;
      if(!CalendarEventById(values[i].event_id, ev)) continue;
      if(ev.importance != CALENDAR_IMPORTANCE_HIGH) continue;

      int diff = (int)(values[i].time - now);
      if(diff >= 0 && diff < nearestSec)
      {
         nearestSec  = diff;
         nearestName = ev.name;
      }
   }

   if(nearestSec < INT_MAX)
   {
      g_newsWarn    = true;
      g_newsMinLeft = (int)MathCeil(nearestSec / 60.0);
      g_newsTitle   = nearestName;

      if((now - g_lastNewsWarnLog) >= 900)
      {
         g_lastNewsWarnLog = now;
         string msg = StringFormat("[EA_WARN] HIGH_IMPACT_NEWS currency=%s minsLeft=%d event=%s",
                                   InpNewsCurrency, g_newsMinLeft, g_newsTitle);
         Print(msg);
         if(InpEnablePopupAlert) Alert(msg);
      }
   }
}

//+------------------------------------------------------------------+
//| Mandatory On-Chart HUB (HUD Dashboard)                           |
//+------------------------------------------------------------------+
bool IsHubEnabled()
{
   if(!InpShowHub) return false;
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)) return false;
   return true;
}

void SetHubLabel(const string id, int yOffset, const string text, color clr, int fontSize = 9, const string font = "Consolas")
{
   string name = g_hubPrefix + id;
   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_CORNER, InpHubCorner);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetString(0, name, OBJPROP_FONT, font);
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
   }
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, InpHubX + 10);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, InpHubY + yOffset);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
}

void CreateHub()
{
   if(!IsHubEnabled()) return;
   string bg = g_hubPrefix + "BG";
   if(ObjectFind(0, bg) < 0)
   {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, InpHubCorner);
      ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, InpHubX);
      ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, InpHubY);
      ObjectSetInteger(0, bg, OBJPROP_XSIZE, 330);
      ObjectSetInteger(0, bg, OBJPROP_YSIZE, 186);
      ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'20,24,32');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_COLOR, C'65,80,105');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bg, OBJPROP_BACK, false);
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
   }
}

void UpdateHub(bool force = false)
{
   if(!IsHubEnabled()) return;
   ulong nowMs = GetTickCount64();
   if(!force && (nowMs - g_lastHubMs) < 300) return;
   g_lastHubMs = nowMs;

   int    posCount = 0;
   double totLots  = 0.0;
   double floatPnL = 0.0;
   GetPositionStats(posCount, totLots, floatPnL);

   double spreadPips = GetCurrentSpreadPips();
   color  spreadClr  = (spreadPips <= InpMaxSpreadPips) ? clrLimeGreen : clrTomato;
   color  pnlClr     = (floatPnL >= 0.0) ? clrLimeGreen : clrTomato;

   string mktStr = g_mktCloseWarn ? StringFormat("WARN: Close in %d min!", g_mktCloseMinLeft) : "OK";
   color  mktClr = g_mktCloseWarn ? clrOrange : clrLimeGreen;

   string newsStr = g_newsWarn
                    ? StringFormat("WARN (%dm): %s", g_newsMinLeft, StringSubstr(g_newsTitle, 0, 20))
                    : (StringLen(g_newsTitle) > 0 ? g_newsTitle : "Clear (next 60m)");
   color  newsClr = g_newsWarn ? clrTomato : clrSilver;

   SetHubLabel("L0",   8, StringFormat("EA HUB | %s | Magic: %I64u", _Symbol, InpMagicNumber), clrGold, 9);
   SetHubLabel("L1",  28, StringFormat("Status : %s", g_statusText), (g_statusText == "RUNNING" || g_statusText == "READY") ? clrDeepSkyBlue : clrOrange);
   SetHubLabel("L2",  46, StringFormat("Spread : %.2f / %.2f pips", spreadPips, InpMaxSpreadPips), spreadClr);
   SetHubLabel("L3",  64, StringFormat("Balance: $%.2f | Eq: $%.2f", AccountInfoDouble(ACCOUNT_BALANCE), AccountInfoDouble(ACCOUNT_EQUITY)), clrWhiteSmoke);
   SetHubLabel("L4",  82, StringFormat("FreeMgn: $%.2f", AccountInfoDouble(ACCOUNT_MARGIN_FREE)), clrSilver);
   SetHubLabel("L5", 100, StringFormat("Pos    : %d / %d | Lots: %.2f", posCount, InpMaxPositions, totLots), clrWhiteSmoke);
   SetHubLabel("L6", 118, StringFormat("Float  : $%.2f", floatPnL), pnlClr);
   SetHubLabel("L7", 138, StringFormat("MktCls : %s", mktStr), mktClr);
   SetHubLabel("L8", 156, StringFormat("NewsHI : %s", newsStr), newsClr);
   ChartRedraw(0);
}

void DestroyHub()
{
   if(StringLen(g_hubPrefix) > 0)
      ObjectsDeleteAll(0, g_hubPrefix);
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   g_pipSize   = GetPipSize();
   g_hubPrefix = "EA_HUB_" + IntegerToString(InpMagicNumber) + "_";

   g_trade.SetExpertMagicNumber(InpMagicNumber);
   g_trade.SetDeviationInPoints(InpSlippagePts);
   g_trade.SetTypeFilling(DetectFillingMode());

   SyncStateFromBroker();
   CheckMarketCloseWarning();
   CheckHighImpactNewsWarning();
   CreateHub();
   UpdateHub(true);

   if(InpDebugLog)
   {
      PrintFormat("[EA_INIT] symbol=%s digits=%d point=%.5f pipSize=%.4f filling=%d stopsLevel=%d volMin=%.4f volMax=%.2f volStep=%.4f spreadPips=%.2f lot=%.4f",
                  _Symbol, _Digits, _Point, g_pipSize,
                  (int)DetectFillingMode(),
                  (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL),
                  SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN),
                  SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX),
                  SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP),
                  GetCurrentSpreadPips(),
                  NormalizeVolume(InpLotSize));
   }

   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   DestroyHub();
   if(InpDebugLog)
      PrintFormat("[EA_DEINIT] symbol=%s reason=%d", _Symbol, reason);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   CheckMarketCloseWarning();
   CheckHighImpactNewsWarning();
   UpdateHub();

   // Replace or adjust IsNewBar() for tick-level strategies (e.g. Grid/Scalper)
   if(!IsNewBar()) return;

   // 1. Spread guard
   if(GetCurrentSpreadPips() > InpMaxSpreadPips)
   {
      LogSkipThrottled("SPREAD_HIGH");
      return;
   }

   // 2. Position limit guard
   if(CountOpenPositions() >= InpMaxPositions)
   {
      LogSkipThrottled("MAX_POSITIONS");
      return;
   }

   g_statusText = "RUNNING";

   // 3. TODO: Implement strategy signal logic here (use closed bar index 1)
   //    Emit [EA_SIGNAL] when triggered, then call ExecuteOrder(ORDER_TYPE_BUY / ORDER_TYPE_SELL)
}

//+------------------------------------------------------------------+
//| Broker-safe order execution                                      |
//+------------------------------------------------------------------+
bool ExecuteOrder(ENUM_ORDER_TYPE orderType)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick))
   {
      Print("[EA_ERROR] SymbolInfoTick failed");
      return false;
   }

   double lots    = NormalizeVolume(InpLotSize);
   double price   = (orderType == ORDER_TYPE_BUY) ? tick.ask : tick.bid;
   double minDist = (SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) + 2) * _Point;

   double slDist = MathMax(InpStopLossPips * g_pipSize, minDist);
   double tpDist = MathMax(InpTakeProfitPips * g_pipSize, minDist);

   double sl = 0.0, tp = 0.0;
   if(orderType == ORDER_TYPE_BUY)
   {
      sl = (InpStopLossPips > 0)   ? NormPrice(price - slDist) : 0.0;
      tp = (InpTakeProfitPips > 0) ? NormPrice(price + tpDist) : 0.0;
   }
   else
   {
      sl = (InpStopLossPips > 0)   ? NormPrice(price + slDist) : 0.0;
      tp = (InpTakeProfitPips > 0) ? NormPrice(price - tpDist) : 0.0;
   }

   if(!HasEnoughMargin(orderType, lots, price))
   {
      LogSkipThrottled("LOW_MARGIN");
      return false;
   }

   bool ok = (orderType == ORDER_TYPE_BUY)
             ? g_trade.Buy(lots, _Symbol, price, sl, tp)
             : g_trade.Sell(lots, _Symbol, price, sl, tp);

   if(InpDebugLog || !ok)
   {
      string tag = ok ? "[EA_ORDER]" : "[EA_ERROR]";
      PrintFormat("%s type=%s lots=%.4f price=%.3f sl=%.3f tp=%.3f retcode=%u desc=%s",
                  tag,
                  (orderType == ORDER_TYPE_BUY ? "BUY" : "SELL"),
                  lots, price, sl, tp,
                  g_trade.ResultRetcode(),
                  g_trade.ResultRetcodeDescription());
   }
   UpdateHub(true);
   return ok;
}
//+------------------------------------------------------------------+
