# MT5 Instance & MCP Setup Guide (Steps 1 & 2)

This guide covers setting up an isolated **MetaTrader 5 Portable Instance** and configuring **MetaEditor MCP** + **MetaTrader 5 MCP** on Windows.

---

## 1. Choose or Setup an MT5 Instance

MetaTrader 5 Strategy Tester requires a **logged-in / synchronized broker account** (e.g., Exness Demo or Real) to validate symbol specifications and pull/read historical bar & tick data.

**Always ask the user which MT5 instance to use before proceeding:**

1. **Option A (Recommended — Running Instance)**: Use a currently open MT5 instance that is already logged in to Exness.
   - `.\scripts\check_environment.ps1` lists all running `terminal64.exe` processes first, along with their resolved Data Folder (`%APPDATA%\MetaQuotes\Terminal\<hash>` or portable root).
2. **Option B (Existing Installed Instance)**: Pick another installed MT5 folder on the machine (e.g., `C:\Program Files\MetaTrader 5 - 1`) that has a logged-in Exness account.
3. **Option C (New Portable Dev Instance)**: Only if the user explicitly wants an isolated portable copy:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\setup_mt5_instance.ps1 -TargetDir "C:\MT5-Dev"
   ```
   Then launch `"C:\MT5-Dev\terminal64.exe" /portable` **once** to log in to an Exness Demo account, open a `XAUUSDm`/`XAUUSD` chart to sync history, and close MT5 when ready.

---

## 2. Setup MetaEditor MCP (Compile & Strategy Tester)

Recommended open-source server: **[dchumari/metaeditor5-mcp](https://github.com/dchumari/metaeditor5-mcp)** (Node.js) or **[PHUICMT/mcp-mt5](https://github.com/PHUICMT/mcp-mt5)**.

### Prerequisites
- Node.js >= 18 (`node -v`)
- `git`

### Install `metaeditor5-mcp`
```powershell
git clone https://github.com/dchumari/metaeditor5-mcp.git C:\Tools\metaeditor5-mcp
cd C:\Tools\metaeditor5-mcp
npm install
npm run build
```

Verify the built entry point exists at `C:\Tools\metaeditor5-mcp\dist\index.js`.

---

## 3. Setup MetaTrader 5 MCP (Market Data & Symbol Specs)

Recommended open-source server: **[Qoyyuum/mcp-metatrader5-server](https://github.com/Qoyyuum/mcp-metatrader5-server)** (Python / `uv`).

### Prerequisites
- Python 3.10+ and [`uv`](https://docs.astral.sh/uv/) (`uv --version`, `uvx --version`)
- Official `MetaTrader5` Python package (installed automatically by `uvx` on Windows)

### Quick Test via `uvx`
```powershell
uvx --from git+https://github.com/Qoyyuum/mcp-metatrader5-server mt5mcp --help
```

*(Note: `mcp-metatrader5-server` connects to a running MT5 terminal via the `MetaTrader5` Python API. Keep a separate terminal or only connect when inspecting symbol specs; close the GUI terminal before running headless Strategy Tester via `terminal64.exe /config:...` on the same portable folder.)*

---

## 4. Register MCP Servers in Your Client

Copy [templates/mcp_config.json](../templates/mcp_config.json) into your AI client's MCP configuration file:
- **Antigravity**: `~/.gemini/config/mcp_config.json` (or workspace `.agents/mcp_config.json`)
- **Claude Desktop**: `%APPDATA%\Claude\claude_desktop_config.json`
- **Cursor**: `.cursor/mcp.json`

Update paths (`C:\\Tools\\metaeditor5-mcp\\dist\\index.js`, `C:\\MT5-Dev\\terminal64.exe`, `C:\\MT5-Dev\\MetaEditor64.exe`) to match your machine, then restart your AI client.

---

## 5. CLI Fallback (No MCP Required)

If MCP tools are not installed or temporarily unavailable, all build, compile, backtest, and log-verification steps work out of the box via PowerShell:
- `.\scripts\compile_ea.ps1` -> wraps `MetaEditor64.exe /compile /log` (auto-resolves portable or `%APPDATA%\MetaQuotes\Terminal\<hash>` Data Folder)
- `.\scripts\run_backtest.ps1` -> generates `tester_smoke.ini` and runs `terminal64.exe /config:...` (supports `-RestartIfRunning` and `-ReopenAfter`)
- `.\scripts\parse_backtest_log.ps1` -> decodes UTF-16LE Strategy Tester logs + HTML/XML reports
- `.\scripts\reopen_mt5.ps1` -> relaunches the user's MT5 instance in a detached process (`Win32_Process.Create`) so MT5 always stays open after completing work

> **Note on Non-Portable MT5 Logs**: Standard installed MT5 stores terminal/tester logs in `%APPDATA%\MetaQuotes\Terminal\<hash>\Tester\logs\` and EA `Print()` logs in `%APPDATA%\MetaQuotes\Tester\<hash>\Agent-*\logs\`.
