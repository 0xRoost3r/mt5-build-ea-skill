//+------------------------------------------------------------------+
//|                                      XAUUSD_DCAMartingaleBuy.mq5 |
//|           BUY-Only DCA Martingale Grid EA for XAUUSD (Exness)    |
//|  - Grouped inputs by function                                    |
//|  - Opens next BUY every $1.00 drop below lowest open BUY         |
//|  - Anti-leapfrog: spread filter + 1 order per trigger + cooldown |
//|  - Closes entire basket when net profit >= $3.00 and restarts    |
//|  - Multi-decimal safe volume normalization vs SymbolInfo         |
//|  - On-Chart HUB + thin dashed AVG BUY line                       |
//|  - 1-hour Market Close & High-Impact Economic Calendar warnings  |
//+------------------------------------------------------------------+
#property copyright "MT5 Build EA Skill"
#property version   "1.10"
#property strict

#include <Trade\Trade.mqh>

//--- 1. Grid & Martingale Settings
input group "=== 1. Grid & Martingale ==="
input ulong  InpMagicNumber      = 20261231; // Magic Number
input double InpBaseLot          = 0.01;     // Initial Lot Size (Level 1)
input double InpLotMultiplier    = 1.50;     // Martingale Lot Multiplier
input bool   InpRoundLotNearest  = false;    // Round Lot to Nearest Step (false = Floor)
input double InpMaxLot           = 1.00;     // Maximum Lot Size per Order
input double InpStepUSD          = 1.00;     // DCA Price Drop Step (USD, e.g. $1.00)
input double InpBasketTargetUSD  = 3.00;     // Basket Net Profit Target (USD)
input int    InpMaxOrders        = 15;       // Max Open BUY Orders in Cycle
input bool   InpRestartOnClose   = true;     // Immediately Start New Cycle After Basket TP

//--- 2. Anti-Leapfrog & Exness Safety
input group "=== 2. Anti-Leapfrog & Exness Safety ==="
input double InpMaxSpreadUSD     = 0.50;     // Max Allowed Spread (USD, e.g. $0.50 = 5 pips)
input int    InpCooldownSeconds  = 3;        // Min Seconds Between DCA Orders (Anti-Gap Spam)
input double InpCommissionPerLot = 0.0;      // Round-Turn Commission per Lot (USD, optional)
input int    InpSlippagePts      = 30;       // Max Deviation / Slippage (Points)

//--- 3. Market Close & Economic Calendar Warnings (1 Hour Ahead)
input group "=== 3. Market Close & High-Impact News Warnings ==="
input bool   InpWarnMarketClose    = true;   // Enable Market Close Warning
input int    InpMarketCloseWarnMin = 60;     // Warn Minutes Before Market Close
input bool   InpWarnHighNews       = true;   // Enable High-Impact News Warning
input int    InpNewsWarnMin        = 60;     // Warn Minutes Before High-Impact News
input string InpNewsCurrency       = "USD";  // Economic Calendar Currency Filter
input bool   InpEnablePopupAlert   = false;  // Also Send MT5 Popup Alert() (Live/Demo)

//--- 4. On-Chart HUB & Grid Visuals
input group "=== 4. On-Chart HUB & AVG Line ==="
input bool             InpShowHub     = true;              // Show On-Chart HUB Panel
input ENUM_BASE_CORNER InpHubCorner   = CORNER_LEFT_UPPER; // HUB Corner
input int              InpHubX        = 14;                // HUB X Offset (px)
input int              InpHubY        = 24;                // HUB Y Offset (px)
input bool             InpShowAvgLine = true;              // Show Thin Dashed AVG BUY Line
input color            InpAvgBuyColor = clrDeepSkyBlue;    // AVG BUY Line Color

//--- 5. Diagnostics
input group "=== 5. Diagnostics ==="
input bool   InpDebugLog         = true;     // Enable Structured Diagnostic Logging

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
double   g_pipSize          = 0.10;
int      g_volDigits        = 2;
string   g_hubPrefix        = "";
string   g_statusText       = "READY";
ulong    g_lastHubMs        = 0;
datetime g_lastOrderTime    = 0;
datetime g_lastSkipLogTime  = 0;
string   g_lastSkipReason   = "";

//--- Warning State
bool     g_mktCloseWarn     = false;
int      g_mktCloseMinLeft  = -1;
datetime g_lastMktWarnLog   = 0;

bool     g_newsWarn         = false;
int      g_newsMinLeft      = -1;
string   g_newsTitle        = "";
datetime g_lastNewsCheck    = 0;
datetime g_lastNewsWarnLog  = 0;

//--- Telemetry for Step 6 verification
int g_cyclesCompleted = 0;
int g_maxLevelReached = 0;
int g_totalOpened     = 0;
int g_skipSpread      = 0;
int g_skipCooldown    = 0;
int g_skipMaxOrders   = 0;
int g_skipMargin      = 0;
int g_mktCloseWarns   = 0;
int g_newsWarns       = 0;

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

double NormalizeVolume(double lots)
{
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(minLot <= 0.0)  minLot  = 0.01;
   if(stepLot <= 0.0) stepLot = minLot;
   if(maxLot <= 0.0)  maxLot  = 100.0;

   int volDigits = GetVolumeDigits(stepLot);
   double upper  = MathMin(maxLot, InpMaxLot);
   if(upper < minLot) upper = minLot;

   if(lots <= minLot) return NormalizeDouble(minLot, volDigits);
   if(lots >= upper)  lots = upper;

   double steps        = (lots - minLot) / stepLot;
   double alignedSteps = InpRoundLotNearest ? MathRound(steps) : MathFloor(steps + 1e-12);
   double res          = minLot + alignedSteps * stepLot;

   res = MathMax(minLot, MathMin(upper, res));
   return NormalizeDouble(res, volDigits);
}

double CalculateNextLot(int currentCount, double latestVolume = 0.0)
{
   if(currentCount <= 0)
      return NormalizeVolume(InpBaseLot);

   double byCount  = InpBaseLot * MathPow(InpLotMultiplier, currentCount);
   double byLatest = (latestVolume > 0.0) ? (latestVolume * InpLotMultiplier) : InpBaseLot;
   // Combining both guarantees geometric progression AND restart/partial-close resilience
   double rawLot   = MathMax(byCount, byLatest);
   return NormalizeVolume(rawLot);
}

//+------------------------------------------------------------------+
//| Mandatory Stateless Recovery: Detect Latest Open Position        |
//+------------------------------------------------------------------+
bool GetLatestPositionInfo(LatestPositionInfo &info, long filterType = POSITION_TYPE_BUY)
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
   if(GetLatestPositionInfo(latest, POSITION_TYPE_BUY))
   {
      g_lastOrderTime = latest.openTime;
      g_statusText    = "RUNNING";
      if(InpDebugLog)
      {
         PrintFormat("[EA_SYNC] Recovered latest BUY: ticket=%I64u vol=%.*f openPrice=%.*f openTime=%s",
                     latest.ticket, g_volDigits, latest.volume, _Digits, latest.openPrice,
                     TimeToString(latest.openTime, TIME_DATE | TIME_SECONDS));
      }
   }
}

bool HasEnoughMargin(double lots, double price)
{
   double marginRequired = 0.0;
   if(!OrderCalcMargin(ORDER_TYPE_BUY, _Symbol, lots, price, marginRequired))
      return false;
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   return (freeMargin > marginRequired * 1.10);
}

void LogSkipThrottled(const string reason, double spreadUSD, int openCount, double extraVal = 0.0)
{
   g_statusText = reason;
   datetime now = TimeCurrent();
   if(!InpDebugLog) return;
   if(reason == g_lastSkipReason && (now - g_lastSkipLogTime) < 60) return;

   g_lastSkipReason  = reason;
   g_lastSkipLogTime = now;
   PrintFormat("[EA_SKIP] symbol=%s reason=%s spreadUSD=%.3f openPos=%d extra=%.3f",
               _Symbol, reason, spreadUSD, openCount, extraVal);
}

//+------------------------------------------------------------------+
//| Collect stats + volume-weighted AVG BUY for all open positions   |
//+------------------------------------------------------------------+
void GetBasketStats(int &count, double &totalLots, double &totalProfit, double &lowestOpenPrice, double &avgBuyPrice)
{
   count           = 0;
   totalLots       = 0.0;
   totalProfit     = 0.0;
   lowestOpenPrice = DBL_MAX;
   avgBuyPrice     = 0.0;
   double weightedSum = 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagicNumber) continue;
      if(PositionGetInteger(POSITION_TYPE) != POSITION_TYPE_BUY) continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double volume    = PositionGetDouble(POSITION_VOLUME);
      double profit    = PositionGetDouble(POSITION_PROFIT);
      double swap      = PositionGetDouble(POSITION_SWAP);
      double commEst   = volume * InpCommissionPerLot;

      count++;
      totalLots   += volume;
      weightedSum += openPrice * volume;
      totalProfit += (profit + swap - commEst);
      if(openPrice < lowestOpenPrice)
         lowestOpenPrice = openPrice;
   }

   if(totalLots > 0.0)
      avgBuyPrice = NormPrice(weightedSum / totalLots);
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
         g_mktCloseWarns++;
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
         g_newsWarns++;
         string msg = StringFormat("[EA_WARN] HIGH_IMPACT_NEWS currency=%s minsLeft=%d event=%s",
                                   InpNewsCurrency, g_newsMinLeft, g_newsTitle);
         Print(msg);
         if(InpEnablePopupAlert) Alert(msg);
      }
   }
}

//+------------------------------------------------------------------+
//| On-Chart HUB & Thin Dashed AVG BUY Line                          |
//+------------------------------------------------------------------+
bool IsVisualEnabled()
{
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)) return false;
   return true;
}

void UpdateAvgBuyLine(int openCount, double avgBuyPrice)
{
   if(!InpShowAvgLine || !IsVisualEnabled()) return;
   string lineName = g_hubPrefix + "AVG_BUY";

   if(openCount <= 0 || avgBuyPrice <= 0.0)
   {
      if(ObjectFind(0, lineName) >= 0) ObjectDelete(0, lineName);
      return;
   }

   if(ObjectFind(0, lineName) < 0)
   {
      ObjectCreate(0, lineName, OBJ_HLINE, 0, 0, avgBuyPrice);
      ObjectSetInteger(0, lineName, OBJPROP_COLOR, InpAvgBuyColor);
      ObjectSetInteger(0, lineName, OBJPROP_STYLE, STYLE_DASH);
      ObjectSetInteger(0, lineName, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, lineName, OBJPROP_BACK, true);
      ObjectSetInteger(0, lineName, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, lineName, OBJPROP_HIDDEN, true);
   }
   ObjectSetDouble(0, lineName, OBJPROP_PRICE, avgBuyPrice);
   ObjectSetString(0, lineName, OBJPROP_TOOLTIP, StringFormat("AVG BUY (%d pos): %.*f", openCount, _Digits, avgBuyPrice));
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
   if(!InpShowHub || !IsVisualEnabled()) return;
   string bg = g_hubPrefix + "BG";
   if(ObjectFind(0, bg) < 0)
   {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, InpHubCorner);
      ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, InpHubX);
      ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, InpHubY);
      ObjectSetInteger(0, bg, OBJPROP_XSIZE, 350);
      ObjectSetInteger(0, bg, OBJPROP_YSIZE, 224);
      ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'18,22,30');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_COLOR, C'65,80,105');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bg, OBJPROP_BACK, false);
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
   }
}

void UpdateVisuals(int openCount, double totalLots, double basketProfit, double lowestOpenPrice, double avgBuyPrice, double spreadUSD, bool force = false)
{
   if(!IsVisualEnabled()) return;
   ulong nowMs = GetTickCount64();
   if(!force && (nowMs - g_lastHubMs) < 300) return;
   g_lastHubMs = nowMs;

   UpdateAvgBuyLine(openCount, avgBuyPrice);

   if(!InpShowHub) return;

   color spreadClr = (spreadUSD <= InpMaxSpreadUSD) ? clrLimeGreen : clrTomato;
   color pnlClr    = (basketProfit >= 0.0) ? clrLimeGreen : clrTomato;
   double nextTrig = (openCount > 0 && lowestOpenPrice < DBL_MAX) ? NormPrice(lowestOpenPrice - InpStepUSD) : 0.0;

   string mktStr  = g_mktCloseWarn ? StringFormat("WARN: Close in %d min!", g_mktCloseMinLeft) : "OK";
   color  mktClr  = g_mktCloseWarn ? clrOrange : clrLimeGreen;
   string newsStr = g_newsWarn
                    ? StringFormat("WARN (%dm): %s", g_newsMinLeft, StringSubstr(g_newsTitle, 0, 20))
                    : (StringLen(g_newsTitle) > 0 ? g_newsTitle : "Clear (next 60m)");
   color  newsClr = g_newsWarn ? clrTomato : clrSilver;

   SetHubLabel("L0",   8, StringFormat("DCA BUY HUB | %s | Magic: %I64u", _Symbol, InpMagicNumber), clrGold, 9);
   SetHubLabel("L1",  28, StringFormat("Status : %s | Cycles: %d", g_statusText, g_cyclesCompleted), (g_statusText == "RUNNING" || g_statusText == "READY") ? clrDeepSkyBlue : clrOrange);
   SetHubLabel("L2",  46, StringFormat("Spread : $%.3f / $%.2f", spreadUSD, InpMaxSpreadUSD), spreadClr);
   SetHubLabel("L3",  64, StringFormat("Balance: $%.2f | Eq: $%.2f", AccountInfoDouble(ACCOUNT_BALANCE), AccountInfoDouble(ACCOUNT_EQUITY)), clrWhiteSmoke);
   SetHubLabel("L4",  82, StringFormat("FreeMgn: $%.2f", AccountInfoDouble(ACCOUNT_MARGIN_FREE)), clrSilver);
   SetHubLabel("L5", 100, StringFormat("Grid   : %d / %d | Lots: %.*f", openCount, InpMaxOrders, g_volDigits, totalLots), clrWhiteSmoke);
   SetHubLabel("L6", 118, StringFormat("AVG BUY: %.*f | NextDCA: %.*f", _Digits, avgBuyPrice, _Digits, nextTrig), clrDeepSkyBlue);
   SetHubLabel("L7", 136, StringFormat("Basket : $%.2f / Target: $%.2f", basketProfit, InpBasketTargetUSD), pnlClr);
   SetHubLabel("L8", 156, StringFormat("MktCls : %s", mktStr), mktClr);
   SetHubLabel("L9", 174, StringFormat("NewsHI : %s", newsStr), newsClr);
   SetHubLabel("L10",194, StringFormat("Step   : $%.2f | Mult: %.2fx | MaxLv: %d", InpStepUSD, InpLotMultiplier, g_maxLevelReached), clrGray);
   ChartRedraw(0);
}

void DestroyVisuals()
{
   if(StringLen(g_hubPrefix) > 0)
      ObjectsDeleteAll(0, g_hubPrefix);
}

//+------------------------------------------------------------------+
//| Close all open BUY positions (iterate backwards!)                |
//+------------------------------------------------------------------+
bool CloseAllBasketPositions(double basketProfit, int openCount)
{
   PrintFormat("[EA_SIGNAL] BASKET_TP_CLOSE openPos=%d netProfit=%.2f target=%.2f",
               openCount, basketProfit, InpBasketTargetUSD);

   bool allClosed = true;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagicNumber) continue;
      if(PositionGetInteger(POSITION_TYPE) != POSITION_TYPE_BUY) continue;

      bool ok = g_trade.PositionClose(ticket, InpSlippagePts);
      uint rc = g_trade.ResultRetcode();
      if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_DONE_PARTIAL))
      {
         allClosed = false;
         PrintFormat("[EA_ERROR] CLOSE_FAIL ticket=%I64u retcode=%u desc=%s",
                     ticket, rc, g_trade.ResultRetcodeDescription());
      }
      else if(InpDebugLog)
      {
         PrintFormat("[EA_ORDER] CLOSE_BUY ticket=%I64u price=%.3f retcode=%u",
                     ticket, g_trade.ResultPrice(), rc);
      }
   }

   return allClosed;
}

//+------------------------------------------------------------------+
//| Open a single BUY order (initial or DCA level)                   |
//+------------------------------------------------------------------+
bool OpenBuyOrder(int levelIndex, double triggerPrice, double spreadUSD, double latestVolume = 0.0)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick))
   {
      Print("[EA_ERROR] SymbolInfoTick failed");
      return false;
   }

   double ask  = NormPrice(tick.ask);
   double lots = CalculateNextLot(levelIndex, latestVolume);

   if(!HasEnoughMargin(lots, ask))
   {
      g_skipMargin++;
      LogSkipThrottled("LOW_MARGIN", spreadUSD, levelIndex, lots);
      return false;
   }

   string comment = StringFormat("DCA_B_L%d", levelIndex + 1);
   bool ok = g_trade.Buy(lots, _Symbol, ask, 0.0, 0.0, comment);
   uint rc = g_trade.ResultRetcode();

   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_DONE_PARTIAL))
   {
      PrintFormat("[EA_ERROR] OPEN_BUY_FAIL level=%d lots=%.*f ask=%.3f retcode=%u desc=%s",
                  levelIndex + 1, g_volDigits, lots, ask, rc, g_trade.ResultRetcodeDescription());
      return false;
   }

   g_lastOrderTime = TimeCurrent();
   g_totalOpened++;
   g_statusText = "RUNNING";
   if(levelIndex + 1 > g_maxLevelReached)
      g_maxLevelReached = levelIndex + 1;

   if(InpDebugLog)
   {
      double fillPrice = g_trade.ResultPrice();
      if(fillPrice <= 0.0) fillPrice = ask;
      PrintFormat("[EA_ORDER] OPEN_BUY level=%d lots=%.*f fill=%.3f spreadUSD=%.3f gapFromTrigger=%.3f retcode=%u",
                  levelIndex + 1, g_volDigits, lots, fillPrice, spreadUSD,
                  (triggerPrice > 0.0 ? (triggerPrice - fillPrice) : 0.0), rc);
   }
   return true;
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   if(InpStepUSD <= 0.0 || InpBasketTargetUSD <= 0.0 || InpBaseLot <= 0.0 || InpLotMultiplier < 1.0)
   {
      Print("[EA_ERROR] Invalid input parameters");
      return(INIT_PARAMETERS_INCORRECT);
   }

   g_pipSize   = GetPipSize();
   g_volDigits = GetVolumeDigits(SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP));
   g_hubPrefix = "EA_HUB_" + IntegerToString(InpMagicNumber) + "_";

   g_trade.SetExpertMagicNumber(InpMagicNumber);
   g_trade.SetDeviationInPoints(InpSlippagePts);
   g_trade.SetTypeFilling(DetectFillingMode());

   SyncStateFromBroker();
   CheckMarketCloseWarning();
   CheckHighImpactNewsWarning();
   CreateHub();

   int    openCount = 0;
   double totalLots = 0.0, basketProfit = 0.0, lowestOpen = DBL_MAX, avgBuy = 0.0;
   GetBasketStats(openCount, totalLots, basketProfit, lowestOpen, avgBuy);

   MqlTick tick;
   double spreadUSD = 0.0;
   if(SymbolInfoTick(_Symbol, tick))
      spreadUSD = tick.ask - tick.bid;

   UpdateVisuals(openCount, totalLots, basketProfit, lowestOpen, avgBuy, spreadUSD, true);

   if(InpDebugLog)
   {
      PrintFormat("[EA_INIT] symbol=%s digits=%d point=%.5f pipSize=%.4f filling=%d volMin=%.4f volMax=%.2f volStep=%.4f volDigits=%d spreadUSD=%.3f stepUSD=%.2f targetUSD=%.2f baseLot=%.*f mult=%.2f maxOrders=%d maxSpreadUSD=%.2f cooldown=%ds",
                  _Symbol, _Digits, _Point, g_pipSize,
                  (int)DetectFillingMode(),
                  SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN),
                  SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX),
                  SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP),
                  g_volDigits, spreadUSD, InpStepUSD, InpBasketTargetUSD,
                  g_volDigits, NormalizeVolume(InpBaseLot),
                  InpLotMultiplier, InpMaxOrders,
                  InpMaxSpreadUSD, InpCooldownSeconds);
   }

   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   DestroyVisuals();
   PrintFormat("[EA_SUMMARY] reason=%d cyclesCompleted=%d totalOpened=%d maxLevel=%d skipSpread=%d skipCooldown=%d skipMaxOrders=%d skipMargin=%d mktCloseWarns=%d newsWarns=%d",
               reason, g_cyclesCompleted, g_totalOpened, g_maxLevelReached,
               g_skipSpread, g_skipCooldown, g_skipMaxOrders, g_skipMargin,
               g_mktCloseWarns, g_newsWarns);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;
   double spreadUSD = tick.ask - tick.bid;

   CheckMarketCloseWarning();
   CheckHighImpactNewsWarning();

   int    openCount       = 0;
   double totalLots       = 0.0;
   double basketProfit    = 0.0;
   double lowestOpenPrice = DBL_MAX;
   double avgBuyPrice     = 0.0;
   GetBasketStats(openCount, totalLots, basketProfit, lowestOpenPrice, avgBuyPrice);

   UpdateVisuals(openCount, totalLots, basketProfit, lowestOpenPrice, avgBuyPrice, spreadUSD);

   //--- 1. Basket Take Profit Check (close all when net profit >= target)
   if(openCount > 0 && basketProfit >= InpBasketTargetUSD)
   {
      bool closedAll = CloseAllBasketPositions(basketProfit, openCount);
      int    remCount = 0;
      double remLots  = 0.0, remProf = 0.0, remLow = DBL_MAX, remAvg = 0.0;
      GetBasketStats(remCount, remLots, remProf, remLow, remAvg);

      if(closedAll && remCount == 0)
      {
         g_cyclesCompleted++;
         if(InpDebugLog)
            PrintFormat("[EA_SIGNAL] CYCLE_COMPLETED cycle=%d profit=%.2f",
                        g_cyclesCompleted, basketProfit);

         if(InpRestartOnClose && spreadUSD <= InpMaxSpreadUSD)
         {
            if(SymbolInfoTick(_Symbol, tick))
               OpenBuyOrder(0, 0.0, tick.ask - tick.bid);
         }
      }

      GetBasketStats(openCount, totalLots, basketProfit, lowestOpenPrice, avgBuyPrice);
      UpdateVisuals(openCount, totalLots, basketProfit, lowestOpenPrice, avgBuyPrice, spreadUSD, true);
      return;
   }

   //--- 2. Spread Guard (Anti-Leapfrog when spread widens)
   if(spreadUSD > InpMaxSpreadUSD)
   {
      g_skipSpread++;
      LogSkipThrottled("SPREAD_HIGH", spreadUSD, openCount, InpMaxSpreadUSD);
      return;
   }

   //--- 3. Start New Cycle if Flat
   if(openCount == 0)
   {
      if(InpCooldownSeconds > 0 && g_lastOrderTime > 0 && (TimeCurrent() - g_lastOrderTime) < InpCooldownSeconds)
      {
         g_skipCooldown++;
         return;
      }
      if(InpDebugLog)
         PrintFormat("[EA_SIGNAL] START_NEW_CYCLE ask=%.3f spreadUSD=%.3f", tick.ask, spreadUSD);
      if(OpenBuyOrder(0, 0.0, spreadUSD))
      {
         GetBasketStats(openCount, totalLots, basketProfit, lowestOpenPrice, avgBuyPrice);
         UpdateVisuals(openCount, totalLots, basketProfit, lowestOpenPrice, avgBuyPrice, spreadUSD, true);
      }
      return;
   }

   //--- 4. Max Orders Guard
   if(openCount >= InpMaxOrders)
   {
      g_skipMaxOrders++;
      LogSkipThrottled("MAX_POSITIONS", spreadUSD, openCount, InpMaxOrders);
      return;
   }

   g_statusText = "RUNNING";

   //--- 5. Anti-Leapfrog DCA Drop Check (uses live latest position for TF/restart safety)
   LatestPositionInfo latest;
   GetLatestPositionInfo(latest, POSITION_TYPE_BUY);
   datetime lastOpenTime = latest.found ? MathMax(g_lastOrderTime, latest.openTime) : g_lastOrderTime;

   double triggerPrice = lowestOpenPrice - InpStepUSD;
   if(tick.ask <= triggerPrice + 1e-9)
   {
      if(InpCooldownSeconds > 0 && lastOpenTime > 0 && (TimeCurrent() - lastOpenTime) < InpCooldownSeconds)
      {
         g_skipCooldown++;
         LogSkipThrottled("COOLDOWN_ANTI_GAP", spreadUSD, openCount, lowestOpenPrice - tick.ask);
         return;
      }

      if(InpDebugLog)
      {
         double dropFromLowest = lowestOpenPrice - tick.ask;
         PrintFormat("[EA_SIGNAL] DCA_TRIGGER level=%d lowestOpen=%.3f latestVol=%.*f ask=%.3f drop=%.3f spreadUSD=%.3f",
                     openCount + 1, lowestOpenPrice, g_volDigits, latest.volume, tick.ask, dropFromLowest, spreadUSD);
      }
      if(OpenBuyOrder(openCount, triggerPrice, spreadUSD, latest.volume))
      {
         GetBasketStats(openCount, totalLots, basketProfit, lowestOpenPrice, avgBuyPrice);
         UpdateVisuals(openCount, totalLots, basketProfit, lowestOpenPrice, avgBuyPrice, spreadUSD, true);
      }
   }
}
//+------------------------------------------------------------------+
