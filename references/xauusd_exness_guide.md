# XAUUSD on Exness Broker — MQL5 Coding Guide (Step 3)

Exness Gold (`XAUUSD`) has specific broker behaviors that commonly break naive MQL5 EAs. Follow every rule in this guide when writing or fixing EAs.

---

## 1. Symbol Naming (Never Hardcode `"XAUUSD"`)

Exness appends account-type suffixes to symbols:
| Exness Account Type | Typical Gold Symbol |
| :--- | :--- |
| Standard / Pro / Raw Spread / Zero | `XAUUSDm` or `XAUUSD` |
| Standard Cent | `XAUUSDc` |
| Zero (legacy/regional) | `XAUUSDz` |

**Rule**: Always use `_Symbol` (or `Symbol()`) inside the EA. Never hardcode `"XAUUSD"` in `OrderSend`, `PositionSelect`, `iMA`, or history filters.

---

## 2. Digits, Points, and Pips on Gold

Exness quotes XAUUSD with **2 or 3 decimal places** (`_Digits == 2` -> `_Point == 0.01`, or `_Digits == 3` -> `_Point == 0.001`).

- **$1.00 price move** = `100 points` (2-digit) or `1000 points` (3-digit).
- **1 Gold Pip ($0.10)** = `10 points` (2-digit) or `100 points` (3-digit).

**Common Bug**: Hardcoding `SL = 50 * _Point` on a 3-digit XAUUSDm feed produces a `$0.05` stop loss — smaller than the spread — causing `10016 Invalid stops` on every single order!

**Rule**: Always use a dynamic pip helper:
```mql5
double GetPipSize()
{
   // For XAUUSD: 1 pip = $0.10 (10 points on 2-digit, 100 points on 3-digit)
   if(_Digits == 3) return _Point * 100.0;
   if(_Digits == 2) return _Point * 10.0;
   // Fallback for 5-digit / 4-digit FX pairs
   if(_Digits == 5) return _Point * 10.0;
   return _Point;
}
```
And always normalize prices before sending orders:
```mql5
double NormPrice(double price)
{
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize > 0.0)
      return NormalizeDouble(MathRound(price / tickSize) * tickSize, _Digits);
   return NormalizeDouble(price, _Digits);
}
```

---

## 3. Order Filling Mode (`10030 Unsupported filling mode`)

Exness accounts support different filling policies (`FOK` vs `IOC`) depending on account type (Standard vs Raw/Zero/Pro).

**Rule**: Auto-detect the filling mode in `OnInit()`:
```mql5
ENUM_ORDER_TYPE_FILLING DetectFillingMode()
{
   long filling = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((filling & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      return ORDER_FILLING_FOK;
   if((filling & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
      return ORDER_FILLING_IOC;
   return ORDER_FILLING_RETURN;
}
```
Apply it immediately: `trade.SetTypeFilling(DetectFillingMode());`.

---

## 4. Volume / Lot Size Normalization — Multi-Decimal Safe (`10014 Invalid volume`)

Exness XAUUSD typically has `VOLUME_MIN = 0.01`, `VOLUME_STEP = 0.01`, `VOLUME_MAX = 200.0` (while other symbols or Cent/Crypto accounts may use `0.001`, `0.0001`, `0.05`, or `0.1`). Naive `MathLog10` or unguarded division can suffer floating-point drift (e.g., `0.029999999999999999`) or produce `0.0` / invalid step multiples.

**Rule**: Always compute volume digits directly from `SYMBOL_VOLUME_STEP`, align to `minLot + k * stepLot` with epsilon `1e-12`, and clamp strictly within `[minLot, maxLot]`:
```mql5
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

   double upper = MathMin(maxLot, capLot);
   if(upper < minLot) upper = minLot;

   if(lots <= minLot) return NormalizeDouble(minLot, GetVolumeDigits(stepLot));
   if(lots >= upper)  lots = upper;

   double steps = (lots - minLot) / stepLot;
   double alignedSteps = useRound ? MathRound(steps) : MathFloor(steps + 1e-12);
   double res = minLot + alignedSteps * stepLot;

   res = MathMax(minLot, MathMin(upper, res));
   return NormalizeDouble(res, GetVolumeDigits(stepLot));
}
```

---

## 5. Stops Level & Freeze Level (`10016 Invalid stops`)

Before placing or modifying SL/TP or pending orders:
```mql5
double minStopDist = (SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) + 2) * _Point;
```
Ensure `|SL - price| >= minStopDist` and `|TP - price| >= minStopDist` (and check against Bid for Buy SL / Ask for Sell SL).

---

## 6. Exness-Specific Risk & Execution Guards

1. **Spread Filter (in Pips, NOT raw points!)**:
   - Normal Exness XAUUSD spread: ~1.0–2.5 pips (Raw/Zero: ~0.0–1.5 pips + commission; Standard: ~1.6–2.5 pips).
   - Daily rollover (21:00–22:00 UTC) and major USD news (CPI/NFP/FOMC): spreads can spike to 5–15+ pips.
   - Express `InpMaxSpreadPips` in **pips** (e.g., `5.0` pips = `$0.50`) and convert using `GetPipSize()` so it works identically on 2-digit and 3-digit feeds.
2. **Dynamic Margin / Leverage**:
   - Exness reduces leverage (increases margin requirements) 15 minutes before high-impact news and before weekend market close (Friday ~19:00 UTC).
   - Always check `OrderCalcMargin(...)` against `AccountInfoDouble(ACCOUNT_MARGIN_FREE)` before sending an order, especially for Grid/Martingale/DCA EAs.
3. **New-Bar Guard**:
   - For bar-based strategies (Trend/Breakout/Indicators), evaluate entry signals on closed bar `index = 1` (not repainting bar `0`) using `iTime(_Symbol, _Period, 0)` change detection.
   - For Grid/Scalper strategies that evaluate on every tick, enforce a strict minimum step distance AND max open positions cap so the bot cannot fire hundreds of duplicate orders on the same tick.

---

## 7. Structured Diagnostic Logging (Required for Step 6)

Include `input bool InpDebugLog = true;` and log using these exact prefixes:
- `[EA_INIT]` — Symbol, Digits, Point, PipSize, FillingMode, StopsLevel, SpreadPips, key parameters
- `[EA_SIGNAL]` — Bar time, direction, indicator values / grid level
- `[EA_ORDER]` — Side, lots, entry, SL, TP, `trade.ResultRetcode()`, `trade.ResultRetcodeDescription()`
- `[EA_SKIP]` — Reason code (e.g. `SPREAD_HIGH`, `MAX_POSITIONS`, `LOW_MARGIN`, `OUTSIDE_SESSION`) — throttle repetitive tick skips (e.g. once per bar) to keep logs readable!
- `[EA_ERROR]` — Unexpected retcode, invalid indicator handle, `CopyBuffer` failure

---

## 8. Mandatory On-Chart HUB (HUD Dashboard Panel)

Every EA built with this skill **MUST** render a clean on-chart **HUB (HUD Dashboard)** so the trader can monitor live status at a glance without opening the Experts/Toolbox tab.

### Required HUB Elements
1. **Header**: EA Name, Version, Magic Number, `_Symbol` (`XAUUSDm` / `XAUUSD`).
2. **Market & Spread**: Live Bid/Ask, Current Spread (USD & Pips) vs `MaxSpread` (color-coded green when OK, red/orange when widened).
3. **Account Health**: Balance, Equity, Free Margin.
4. **Position / Basket State**: Open Positions count, Total Lots, Net Floating PnL (color-coded profit/loss) vs Target Profit (if applicable).
5. **Strategy Telemetry**: Current state (`RUNNING`, `SPREAD_HIGH`, `MAX_POSITIONS`, `PAUSED`, etc.) + strategy-specific info (e.g., Grid Level, Lowest Entry, Next DCA Trigger Price, or Signal Indicator state).
6. **1-Hour Advance Warnings**: Live status row for **Market Close** (`<= 60 min`) and **High-Impact Economic Calendar (`USD`)** (`<= 60 min`), highlighted in orange/red when active.

### Grid / DCA Visual Requirement: Thin Dashed AVG BUY / AVG SELL Lines
- Whenever an EA uses a **Grid / DCA / Martingale** entry method, it **MUST** draw a thin dashed horizontal line (`OBJ_HLINE`, `OBJPROP_STYLE = STYLE_DOT` or `STYLE_DASH`, `OBJPROP_WIDTH = 1`) at the volume-weighted average entry price:
  - `avgBuy = sum(openPrice_i * lot_i) / sum(lot_i)` (e.g., `clrDodgerBlue` / `clrDeepSkyBlue`)
  - `avgSell = sum(openPrice_i * lot_i) / sum(lot_i)` (e.g., `clrOrangeRed` / `clrTomato`)
- Delete the line automatically when open positions for that side drop to `0`, and delete all objects under `g_hubPrefix` in `OnDeinit()`.

---

## 9. Input Grouping & 1-Hour Warning Standards

1. **Mandatory `input group` Organization**: Group all inputs into logical sections using `input group "=== 1. ... ==="` (Strategy, Grid/Risk, Safety & Spread, Market Close & News Warnings, HUB & Visuals, Diagnostics). Never dump flat ungrouped inputs.
2. **Market Close 1-Hour Warning**: Query `SymbolInfoSessionTrade(_Symbol, (ENUM_DAY_OF_WEEK)dt.day_of_week, idx, sFrom, sTo)` to find the broker's real session close time for today. When `0 < minutesToClose <= InpMarketCloseWarnMin` (default `60`), display warning on HUB and emit a throttled `[EA_WARN]` (plus optional `Alert()`).
3. **Economic Calendar HIGH Impact 1-Hour Warning**: Poll `CalendarValueHistory(values, now, now + InpNewsWarnMin * 60, NULL, "USD")` every 60 seconds, inspect `CalendarEventById(values[i].event_id, ev)`, and filter `ev.importance == CALENDAR_IMPORTANCE_HIGH`. Display the nearest upcoming high-impact event name & countdown on HUB and emit a throttled `[EA_WARN]` (plus optional `Alert()`). In Strategy Tester (`MQL_TESTER`), handle unavailable calendar DB gracefully without logging `[EA_ERROR]`.

---

## 10. Stateless Recovery: Detecting the Latest Open Position

Switching chart timeframes (`M1 -> M15`) or restarting MT5 triggers `OnDeinit()` -> `OnInit()`, wiping all in-memory global variables (`g_lastOrderTime`, `g_level`, `g_lastLot`, etc.).

**Rule**: Never trust in-memory globals as the source of truth for open trades. Every EA **MUST** provide a `GetLatestPositionInfo(...)` function that scans live broker positions (`_Symbol` + `InpMagicNumber`) using `POSITION_TIME_MSC` (tie-breaking by `POSITION_TICKET`):

```mql5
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
```

### How to Use It Safely
1. **In `OnInit()`**: Call `GetLatestPositionInfo()` to immediately restore `g_lastOrderTime = info.openTime` and log `[EA_SYNC]` with the recovered ticket, volume, open price, and open time.
2. **Next Volume Calculation (Grid / Martingale)**: Combine `openCount` and `latest.volume` via `MathMax(baseLot * MathPow(mult, openCount), latest.volume * mult)` before passing to `NormalizeVolume()`. This guarantees:
   - Volume never resets to `InpBaseLot` after a TF switch, MT5 restart, or manual close of an earlier level.
   - Small multipliers (e.g., `0.01 * 1.5` floored to `0.01`) never get permanently stuck at `0.01`.

### Implementation Rules
- Expose `input bool InpShowHub = true;` and corner/offset inputs (`InpHubCorner`, `InpHubX`, `InpHubY`).
- Use a unique object name prefix: `string g_hubPrefix = "EA_HUB_" + IntegerToString(InpMagicNumber) + "_";`.
- **Non-visual backtest guard (Mandatory)**: Skip creating/updating HUD objects when `MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)` so headless smoke backtests run at maximum speed.
- **Throttle redraws**: Update HUB at most once every 250–500 ms (or on trade state change) using `GetTickCount64()`.
- **Clean teardown**: Always run `ObjectsDeleteAll(0, g_hubPrefix);` in `OnDeinit()` so no orphan labels remain on the chart.
- See [templates/ea_template.mq5](../templates/ea_template.mq5) for the standard dark-theme HUB implementation.
