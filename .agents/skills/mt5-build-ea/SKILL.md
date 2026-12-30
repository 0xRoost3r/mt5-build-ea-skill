---
name: mt5-build-ea
description: >-
  End-to-end MetaTrader 5 (MT5) Expert Advisor (EA) build, compile,
  smoke-backtest, and log-verification protocol on Windows, prioritized for
  XAUUSD on Exness Broker. Activate when the user requests building, fixing,
  compiling, backtesting, or verifying any MQL5 EA (Grid, DCA, Martingale,
  Scalper, Trend, Breakout, SMC).
---

# WORKSPACE_ENTRY: mt5-build-ea

DELEGATE_TO: [../../../SKILL.md](../../../SKILL.md)

LOAD_ON_DEMAND:
- MCP & Instance Setup: [../../../references/mcp_setup.md](../../../references/mcp_setup.md)
- Exness XAUUSD Invariants: [../../../references/xauusd_exness_guide.md](../../../references/xauusd_exness_guide.md)
- Verification & Triage Matrix: [../../../references/backtest_verification.md](../../../references/backtest_verification.md)
- Production EA Skeleton: [../../../templates/ea_template.mq5](../../../templates/ea_template.mq5)
- Automation Scripts: `../../../scripts/` (`check_environment.ps1`, `setup_mt5_instance.ps1`, `compile_ea.ps1`, `run_backtest.ps1`, `parse_backtest_log.ps1`, `reopen_mt5.ps1`, `qa_verify_repo.ps1`)
