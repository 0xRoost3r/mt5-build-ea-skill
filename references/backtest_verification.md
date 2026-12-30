# Smoke Backtest & Log Verification Guide (Steps 5, 6, 7)

Compiling with `0 errors` only proves valid MQL5 syntax — **not** valid trading logic. Every EA must pass a short-window **Smoke Backtest** and **Log Verification** before delivery.

---

## 1. Smoke Backtest Parameters (Step 5)

| Parameter | Recommended Smoke Value | Why |
| :--- | :--- | :--- |
| **Window** | 2–4 weeks (default: 1 recent month) | Fast enough (< 30s) to iterate, long enough to span multiple XAUUSD sessions/trends/ranges |
| **Symbol** | `XAUUSDm` (or `XAUUSD`) | Matches Exness Gold contract specs |
| **Timeframe** | Strategy's native TF (e.g., `M5`, `M15`, `H1`) | Tests exact bar frequency |
| **Modeling** | `Model=1` (1-min OHLC) for speed; `Model=4` (Real ticks) for tick-sensitive Grid/Scalpers | Catches spread & intra-bar SL/TP issues |
| **Deposit** | `$10,000` (or user-specified) | Prevents false margin-out on normal lot sizes |
| **Leverage** | `1:500` or `1:2000` | Representative of Exness accounts |

---

## 2. Verification Rubric (Step 6)

Run `.\scripts\parse_backtest_log.ps1` and inspect both the **Tester Journal Log** and **HTML/XML Report**.

### Gate A — Runtime Health (MUST PASS)
- `OnInit` returned `INIT_SUCCEEDED` (`[EA_INIT]` present in log).
- **0 fatal MQL5 runtime errors**: no `array out of range`, `zero divide`, `invalid pointer`, `stack overflow`, `critical runtime error`.
- **0 unhandled trade server errors**: no repeated `10014`, `10015`, `10016`, `10019`, `10027`, `10030`, `4756`.

### Gate B — Trade Activity Sanity (Strategy-Aware)

| Strategy Type | Minimum Expected in 1-Month XAUUSD Smoke Test | Red Flags (FAIL) |
| :--- | :--- | :--- |
| **Grid / DCA / Martingale** | >= 5 trades; evidence of grid expansion (level >= 2) AND basket/TP closure | 0 trades; only 1 trade stuck all month; never opens level 2 despite $30–$100 Gold moves; hundreds of orders at the exact same price |
| **Scalper (M1–M15)** | >= 10 trades; reasonable hold time | 0–2 trades in 1 month; > 500 trades in 1 day (missing bar/cooldown lock) |
| **Trend / Breakout (M15–H1)** | >= 3–5 trades; both BUY & SELL (if bidirectional) | 0 trades; 100% BUY and 0 SELL (broken short condition); SL/TP hit on same bar every time (point vs pip bug) |
| **General** | >= 1 trade matching entry/exit rules | 0 trades without explicit macro-filter justification |

### Gate C — Order, Code Quality & Log Consistency
- **Input Grouping**: Confirm inputs are clearly organized with `input group` by function.
- **Volume Rounding**: Confirm `NormalizeVolume` checks `SYMBOL_VOLUME_MIN`, `SYMBOL_VOLUME_MAX`, `SYMBOL_VOLUME_STEP` with multi-decimal precision (no `10014 Invalid volume`).
- **HUB & Grid AVG Lines**: Confirm On-Chart HUB is implemented (with non-visual tester guard and `OnDeinit` cleanup), and Grid/DCA EAs draw thin dashed `AVG BUY` / `AVG SELL` lines.
- **1-Hour Warnings**: Confirm Market Close (`SymbolInfoSessionTrade`) and High-Impact Economic Calendar (`CalendarValueHistory`) 1-hour warning logic is present and does not emit false errors in Strategy Tester.
- **Latest-Position State Recovery**: Confirm `GetLatestPositionInfo()` exists, is called in `OnInit()` to restore state (`openTime`, `volume`, `openPrice`), and is used when calculating the next order's volume/cooldown so timeframe switches or MT5 restarts cannot corrupt state.
- Check `[EA_SKIP]` counts: if 99% of signals were skipped because of `SPREAD_HIGH`, the spread threshold is likely using raw points instead of pips!
- Spot-check 3–5 closed deals from the report: verify entry price, lot size, SL/TP distance (in USD/pips for Gold), and close reason (`tp`, `sl`, `so`, or EA close).

---

## 3. Root-Cause Triage Table (Step 7 -> Return to Step 3)

| Symptom / MT5 Error Code | Likely Root Cause | Action in Step 3 (Code Fix) |
| :--- | :--- | :--- |
| **0 trades in 1 month** | 1) Spread filter too tight (points vs pips)<br>2) Entry condition impossible (e.g., `RSI < 30 && RSI > 70` or wrong buffer index)<br>3) `CopyBuffer` returned `-1` or not enough bars<br>4) Session filter hours inverted / wrong broker timezone | Check `[EA_INIT]` & `[EA_SKIP]` in log; fix pip conversion, indicator handle/buffer indexing, or session time logic. |
| **`10030` Unsupported filling mode** | Hardcoded `ORDER_FILLING_FOK` or `RETURN` on an Exness account requiring `IOC` (or vice versa) | Use `DetectFillingMode()` reading `SYMBOL_FILLING_MODE` in `OnInit()`. |
| **`10016` Invalid stops** | SL/TP distance smaller than `SYMBOL_TRADE_STOPS_LEVEL`, or SL/TP placed on wrong side of Bid/Ask, or point vs pip bug (10x/100x too tight) | Fix `GetPipSize()`, enforce `minStopDist`, verify Buy SL < Bid < Buy TP and Sell TP < Ask < Sell SL. |
| **`10014` Invalid volume** | Lot size `< VOLUME_MIN`, `> VOLUME_MAX`, or not a multiple of `VOLUME_STEP` (e.g. `0.015` from martingale multiplier) | Pass all lot calculations through `NormalizeVolume()`. |
| **`10015` Invalid price** | Price not normalized to `_Digits` / `SYMBOL_TRADE_TICK_SIZE`, or stale quote | Use `NormPrice()` and refresh `SymbolInfoTick()` right before `OrderSend`. |
| **`10019` Not enough money** | Lot size too large for deposit/leverage, or runaway grid without `InpMaxPositions` cap | Add `OrderCalcMargin` check, cap `InpMaxPositions` / `InpMaxLot`, lower base lot. |
| **`4756` Trade request failed** | Generic `CTrade` failure — inspect `trade.ResultRetcode()` right next to it | Log both `ResultRetcode()` and `ResultRetcodeDescription()` to see the underlying 100xx code. |
| **1000s of orders at same price** | Missing new-bar check or missing position count / minimum grid distance check | Add `IsNewBar()` or check distance from last open position price before opening next grid level. |
| **Grid never closes basket** | Profit calculation mixes points/currency, or `PositionSelectByTicket` loop skips positions when closing forward (`for i=0..total-1`) | Always iterate **backwards** (`for(int i = PositionsTotal() - 1; i >= 0; i--)`) when closing multiple positions! |
| **Only BUY or only SELL trades** | Copy-paste bug in short condition (e.g., comparing Ask/Bid wrong, or `>` instead of `<`) | Audit symmetric BUY vs SELL entry and SL/TP formulas. |

---

## 4. Loop Exit Rule

- Fix the root cause in `.mq5` -> **Step 4 (Compile)** -> **Step 5 (Smoke Backtest)** -> **Step 6 (Verify)**.
- Maximum **5 automated iterations**. If the issue persists after 5 loops, stop and present the exact log lines, report summary, and remaining blocker to the user.
