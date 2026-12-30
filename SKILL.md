---
name: mt5-build-ea
description: >-
  End-to-end MetaTrader 5 (MT5) Expert Advisor (EA) build, compile,
  smoke-backtest, and log-verification protocol on Windows, prioritized for
  XAUUSD on Exness Broker. Activate when the user requests building, fixing,
  compiling, backtesting, or verifying any MQL5 EA (Grid, DCA, Martingale,
  Scalper, Trend, Breakout, SMC).
---

# AGENT_PROTOCOL: MT5_EA_BUILD_V2 (XAUUSD / Exness-First)

> **Notation**: `MUST` = hard invariant | `NEVER` = forbidden | `ASK_USER` = blocking user prompt | `GATE(x)` = must evaluate TRUE to advance | `FAIL => GOTO(Sn)` = deterministic loopback.

<state_machine>
```text
INIT -> S1_INSTANCE -> S2_MCP -> S3_CODE -> S4_COMPILE -> S5_SMOKE -> S6_VERIFY -> S7_DONE
                                    ▲                                     │
                                    └───────── FAIL (iter <= 5) ──────────┘
```
- **Core Axiom**: `COMPILE_OK != LOGIC_OK`. Never declare `S7_DONE` without `G_COMPILE ∧ G_RUNTIME ∧ G_ACTIVITY ∧ G_CODE_QA ∧ G_REOPEN`.
- **Loop Cap**: `MAX_ITER = 5`. If `iter > 5` and `FAIL`, HALT and report exact log lines + root-cause hypothesis to user.
</state_machine>

---

<stage id="S1_INSTANCE" mode="INTERACTIVE">
1. EXEC: `powershell -ExecutionPolicy Bypass -File .\scripts\check_environment.ps1`
2. **ASK_USER** which MT5 instance to target (`NEVER` silently clone a portable instance without asking):
   - `P1 (DEFAULT/RECOMMENDED)`: Running `terminal64.exe` instance (already logged in -> synchronized broker specs & history).
   - `P2`: Existing installed MT5 instance on disk.
   - `P3`: New portable dev instance (`.\scripts\setup_mt5_instance.ps1 -TargetDir "C:\MT5-Dev"`) — only if user explicitly selects P3; remind user to log in to Exness Demo once.
3. RESOLVE: `Mt5Dir`, `DataDir` (portable root OR `%APPDATA%\MetaQuotes\Terminal\<hash>`), and exact Exness symbol (`XAUUSDm` | `XAUUSD` | `XAUUSDc` | `XAUUSDz`).
4. REF: [references/mcp_setup.md](./references/mcp_setup.md)
</stage>

<stage id="S2_MCP" mode="DUAL_PATH">
- **IF** `metaeditor5` / `mcp-metatrader5-server` tools exist in active toolset -> prefer MCP tools for symbol spec inspection, compile, and tester launch.
- **ELSE** -> activate **CLI_FALLBACK** (`scripts/compile_ea.ps1`, `scripts/run_backtest.ps1`, `scripts/parse_backtest_log.ps1`, `scripts/reopen_mt5.ps1`) with zero blocker.
- MCP config template: [templates/mcp_config.json](./templates/mcp_config.json)
</stage>

<stage id="S3_CODE" target="MQL5 (.mq5)">
Base new EAs on [templates/ea_template.mq5](./templates/ea_template.mq5). Reference patterns: [references/xauusd_exness_guide.md](./references/xauusd_exness_guide.md).

<invariants>
- **I1 [INPUT_GROUPS]**: `MUST` organize all inputs with `input group "=== N. <Domain> ==="` (Strategy/Risk, Safety/Spread, Warnings, HUB/Visuals, Diagnostics). `NEVER` emit flat ungrouped inputs.
- **I2 [SYMBOL_DYN]**: `NEVER` hardcode `"XAUUSD"`. Always use `_Symbol`, `NormPrice()` via `SYMBOL_TRADE_TICK_SIZE`, and dynamic `GetPipSize()` (`3-digit => 100*_Point`, `2-digit => 10*_Point`).
- **I3 [FILLING_DYN]**: Detect `SYMBOL_FILLING_MODE` (`FOK` -> `IOC` -> `RETURN`) in `OnInit()` and bind via `CTrade::SetTypeFilling()`.
- **I4 [VOL_SAFE]**: `NormalizeVolume()` `MUST` derive digits directly from `SYMBOL_VOLUME_STEP` (handles `0.0001..1.0`, `0.05`, etc.), align via `minLot + k*stepLot` with `1e-12` epsilon, and clamp to `[SYMBOL_VOLUME_MIN, min(SYMBOL_VOLUME_MAX, InpMaxLot)]`.
- **I5 [STATELESS_RECOVERY]**: `MUST` implement `GetLatestPositionInfo()` scanning live positions (`_Symbol ∧ InpMagicNumber`) by max `POSITION_TIME_MSC` (tie-break `POSITION_TICKET`). Call `SyncStateFromBroker()` in `OnInit()` (`[EA_SYNC]`) and before every follow-up order so TF switch or MT5 restart `NEVER` loses state or miscalculates next volume (`nextLot = max(base*mult^count, latest.vol*mult)`).
- **I6 [EXNESS_GUARDS]**: Spread filter in USD/pips (not raw points), `OrderCalcMargin` check vs `ACCOUNT_MARGIN_FREE`, `SYMBOL_TRADE_STOPS_LEVEL` check, backwards loop (`PositionsTotal()-1 -> 0`) on multi-close, and anti-leapfrog (spread guard + 1 order per trigger + cooldown) for Grid/DCA.
- **I7 [WARN_1H]**:
  - `MarketClose<=60m`: query `SymbolInfoSessionTrade()` dynamically; ignore `toSec==86400` if next day starts at `00:00` (seamless midnight continuity); emit HUB warning + throttled `[EA_WARN]` + optional `Alert()`.
  - `CalendarHIGH<=60m`: poll `CalendarValueHistory()` + `CalendarEventById()` (`CALENDAR_IMPORTANCE_HIGH`, `USD`) every 60s; in `MQL_TESTER` degrade gracefully (`N/A (Tester)`, zero `[EA_ERROR]`).
- **I8 [HUB_AND_AVG]**:
  - Every EA `MUST` render on-chart HUB (`InpShowHub=true`, unique `g_hubPrefix`, throttled >=250ms) showing: Symbol/Magic, Status, Spread vs Max, Balance/Equity/FreeMargin, Positions/Lots, Floating PnL vs Target, MarketClose & NewsHI warnings.
  - Grid/DCA EAs `MUST` draw thin dashed `AVG BUY`/`AVG SELL` line (`OBJ_HLINE`, `STYLE_DASH`, `OBJPROP_WIDTH=1`) at volume-weighted avg price; delete when flat.
  - Guard: skip all chart objects when `MQL_TESTER ∧ !MQL_VISUAL_MODE`. Cleanup: `ObjectsDeleteAll(0, g_hubPrefix)` in `OnDeinit()`.
- **I9 [STRUCTURED_LOGS]**: Emit `[EA_INIT]`, `[EA_SYNC]`, `[EA_SIGNAL]`, `[EA_ORDER]`, `[EA_SKIP]` (throttled), `[EA_WARN]`, `[EA_ERROR]`, `[EA_SUMMARY]`.
</invariants>
</stage>

<stage id="S4_COMPILE" gate="G_COMPILE">
- EXEC (CLI): `powershell -ExecutionPolicy Bypass -File .\scripts\compile_ea.ps1 -Mt5Dir "<Mt5Dir>" -SourceFile "<PathToMq5>" -FailOnWarnings`
- **GATE(`G_COMPILE`)**: `errors == 0 ∧ warnings == 0 ∧ exists(.ex5)`.
- `FAIL => GOTO(S3_CODE)`.
</stage>

<stage id="S5_SMOKE" window="2-4w">
- Note: MT5 ignores `/config:` when an instance using the same `DataDir` is already open. Confirm with user before using `-RestartIfRunning`.
- EXEC (CLI):
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\scripts\run_backtest.ps1 `
    -Mt5Dir "<Mt5Dir>" -Expert "<Name>.ex5" -Symbol "XAUUSDm" -Period "M1" `
    -FromDate "<YYYY.MM.DD>" -ToDate "<YYYY.MM.DD>" -Deposit 10000 -Model 1 `
    -RestartIfRunning -ReopenAfter
  ```
- Modeling: `Model=1` (1m OHLC, fast smoke) | `Model=4` (Real ticks, precision verification).
- Template: [templates/tester.ini](./templates/tester.ini)
</stage>

<stage id="S6_VERIFY" gates="G_RUNTIME ∧ G_ACTIVITY ∧ G_CODE_QA">
- EXEC (CLI):
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\scripts\parse_backtest_log.ps1 `
    -Mt5Dir "<Mt5Dir>" -StrategyType "<general|grid|scalper|trend|breakout>"
  ```
- **GATE(`G_RUNTIME`)**: `[EA_INIT] >= 1` ∧ `fatalErrors == 0` ∧ `retcodeErrors(10014|10015|10016|10019|10030|4756) == 0`.
- **GATE(`G_ACTIVITY`)**:
  - `grid`: `trades >= 5` ∧ multi-level expansion (`maxLevel >= 2`) ∧ basket close verified.
  - `scalper`: `trades >= 10` ∧ no same-tick spam.
  - `trend|breakout`: `trades >= 3` ∧ expected directional symmetry.
  - `NEVER` accept `0 trades` on a 1-month XAUUSD smoke window without explicit macro justification.
- **GATE(`G_CODE_QA`)**: Verify `I1..I9` satisfied + sample `[EA_ORDER]`/`[EA_SKIP]`/`[EA_WARN]`/`[EA_SUMMARY]` consistent with strategy intent.
- Triage matrix: [references/backtest_verification.md](./references/backtest_verification.md)
- `FAIL => diagnose(triage_map) => GOTO(S3_CODE)`.
</stage>

<stage id="S7_DONE" gate="G_REOPEN">
1. **ALWAYS REOPEN MT5** detached if MT5 was closed/restarted during testing:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\reopen_mt5.ps1 -Mt5Dir "<Mt5Dir>"
   ```
   *(Pass `-Portable` for portable instances.)*
2. REPORT concise verification summary to user: `.mq5`/`.ex5` paths, test params, Total Trades, Buy/Sell split, Net Profit, Max DD, `Errors=0`, invariant compliance (`I1..I9`), and confirmation MT5 is open.
</stage>
