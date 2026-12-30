<p align="center">
  <img src="./assets/hero-banner.png" alt="MT5 Build EA Skill — End-to-End AI Agent Pipeline for XAUUSD" width="100%" />
</p>

# MT5 Build EA Skill (`mt5-build-ea`)

[![Platform](https://img.shields.io/badge/Platform-Windows%20%7C%20MetaTrader%205-0078D6)](#)
[![Broker](https://img.shields.io/badge/Broker%20Priority-Exness%20XAUUSD-F5C518)](#)
[![Agent Skill](https://img.shields.io/badge/Agent%20Skill-Antigravity%20%7C%20Claude%20Code%20%7C%20Cursor-10B981)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

**Skill AI Agent chuẩn hóa quy trình xây dựng Expert Advisor (EA) cho MetaTrader 5 end-to-end** — từ chọn MT5 Instance, tích hợp MCP MetaEditor/MetaTrader (kèm CLI fallback), viết code MQL5 chuẩn sản xuất cho **XAUUSD sàn Exness**, biên dịch **0 errors / 0 warnings**, chạy **Smoke Backtest**, phân tích **Agent Log + HTML Report** để verify logic thực tế, cho đến vòng lặp tự sửa lỗi và tự động mở lại MT5 cho người dùng.

> `SKILL.md` được viết theo **Agent Protocol DSL** (cấu trúc state-machine + invariants cô đọng tối ưu cho LLM-to-LLM execution), giảm tải token và tăng độ tuân thủ quy trình.

---

## Quy trình 7 bước khép kín

<p align="center">
  <img src="./assets/pipeline-demo.gif" alt="MT5 Build EA Skill — 7-Step Closed-Loop Pipeline Demo" width="100%" />
</p>

```text
[1. Chọn MT5 Instance (ưu tiên bản đang mở)]
        │
        ▼
[2. MCP MetaEditor & MCP MetaTrader] (hoặc PowerShell CLI fallback)
        │
        ▼
┌──► [3. Viết / Sửa code MQL5 theo 9 Invariants chuẩn Exness XAUUSD]
│            │
│            ▼
│    [4. Compile (.mq5 -> .ex5, Gate: 0 errors & 0 warnings)]
│            │
│            ▼
│    [5. Smoke Backtest ngắn hạn (2–4 tuần trên XAUUSDm/XAUUSD)]
│            │
│            ▼
│    [6. Đọc Agent Log (từ [EA_INIT] gần nhất) + HTML Report]
│            │
└── FAIL ◄───┴── PASS ──► [7. Tự động mở lại MT5 detached + Báo cáo]
```

### 9 Invariants bắt buộc cho mọi EA (`I1`–`I9`)
1. **`I1` Nhóm Input rõ ràng**: Mọi input đều được tổ chức bằng `input group "=== N. ... ==="` theo chức năng.
2. **`I2` Không hardcode symbol/digits**: Luôn dùng `_Symbol`, `NormPrice()` theo `SYMBOL_TRADE_TICK_SIZE`, và `GetPipSize()` hỗ trợ cả báo giá 2 digits & 3 digits.
3. **`I3` Tự nhận diện Filling Mode**: Đọc `SYMBOL_FILLING_MODE` (`FOK` -> `IOC` -> `RETURN`) trong `OnInit()`.
4. **`I4` Chuẩn hóa Volume đa chữ số thập phân**: Đếm chữ số trực tiếp từ `SYMBOL_VOLUME_STEP` (an toàn cho `0.0001`..`1.0`, `0.05`), căn bước với epsilon `1e-12`, clamp theo `[VOLUME_MIN, min(VOLUME_MAX, InpMaxLot)]`.
5. **`I5` Nhận diện vị thế mới nhất (Stateless Recovery)**: Hàm `GetLatestPositionInfo()` + `SyncStateFromBroker()` khôi phục state (`ticket`, `volume`, `openPrice`, `openTime`) từ broker ở `OnInit()` và trước mỗi lệnh mới — chuyển timeframe hoặc restart MT5 không bao giờ mất state hay tính sai volume.
6. **`I6` Bộ lọc an toàn Exness**: Lọc spread theo USD/pips, kiểm tra `OrderCalcMargin`, tôn trọng `STOPS_LEVEL`, đóng ngược từ cuối danh sách, chống nhảy cóc lệnh khi gap/giãn spread.
7. **`I7` Cảnh báo trước 1 giờ (60 phút)**:
   - Sắp đóng phiên (`SymbolInfoSessionTrade`, bỏ qua điểm nối 24:00->00:00 liên tục giữa tuần).
   - Tin **Economic Calendar HIGH impact** (`CalendarValueHistory` + `CalendarEventById`, degrade an toàn trong Strategy Tester).
8. **`I8` Bắt buộc có HUB + Đường AVG Grid**: Bảng HUB trên chart hiển thị toàn bộ thông số thời gian thực (tự tắt trong non-visual backtest, dọn sạch ở `OnDeinit()`). EA dạng Grid/DCA bắt buộc vẽ đường nét đứt mỏng `AVG BUY` / `AVG SELL` (`STYLE_DASH`, width `1`).
9. **`I9` Log cấu trúc**: `[EA_INIT]`, `[EA_SYNC]`, `[EA_SIGNAL]`, `[EA_ORDER]`, `[EA_SKIP]`, `[EA_WARN]`, `[EA_ERROR]`, `[EA_SUMMARY]`.

---

## Cài đặt & Sử dụng

### Cách 1: Antigravity (Workspace hoặc Global)
- **Workspace**: Clone repo này hoặc copy vào `.agents/skills/mt5-build-ea/`.
- **Global**: Copy toàn bộ repo vào `~/.gemini/config/skills/mt5-build-ea/`.

### Cách 2: Claude Code / Cursor / Codex
- **Claude Code**: Copy vào `~/.claude/skills/mt5-build-ea/` hoặc `.claude/skills/mt5-build-ea/`.
- **Cursor / Codex**: Tham chiếu trực tiếp [SKILL.md](./SKILL.md).

### Ví dụ câu lệnh cho AI Agent
> *"/mt5-build-ea viết bot DCA Martingale BUY cho XAUUSDm Exness, cách 1$ giảm mở 1 vị thế mới (anti nhảy cóc khi tuột 2–3$ hoặc giãn spread), tổng lưới lãi 3$ đóng hết và mở chu kỳ mới."*

---

## Cấu trúc thư mục

```text
mt5-build-ea-skill/
├── SKILL.md                             # Agent Protocol DSL (LLM-optimized)
├── README.md                            # Tài liệu hướng dẫn công khai
├── LICENSE                              # MIT License
├── .gitignore
├── .agents/skills/mt5-build-ea/SKILL.md # Workspace discovery entry (Antigravity)
├── assets/
│   ├── hero-banner.png                  # Hero banner công khai cho GitHub
│   └── pipeline-demo.gif                # GIF minh họa quy trình 7 bước + EA HUB + AVG BUY
├── references/
│   ├── mcp_setup.md                     # Hướng dẫn chọn MT5 Instance & cài 2 MCP server
│   ├── xauusd_exness_guide.md           # Chi tiết kỹ thuật MQL5 chuẩn Exness XAUUSD
│   └── backtest_verification.md         # Tiêu chí verify & bảng tra mã lỗi MT5
├── templates/
│   ├── ea_template.mq5                  # Khung EA chuẩn (đủ I1–I9, compile 0 errors/warnings)
│   ├── tester.ini                       # Mẫu cấu hình Strategy Tester
│   └── mcp_config.json                  # Mẫu cấu hình MetaEditor MCP + MT5 MCP
├── examples/
│   └── XAUUSD_DCAMartingaleBuy.mq5      # EA mẫu hoàn chỉnh đã qua compile & smoke backtest
└── scripts/
    ├── check_environment.ps1            # Quét MT5 đang mở/đã cài + DataDir + MCP toolchains
    ├── setup_mt5_instance.ps1           # Tạo bản MT5 Portable (tự sync MQL5\Include)
    ├── compile_ea.ps1                   # Compile .mq5 qua MetaEditor64.exe & đọc log UTF-16LE
    ├── run_backtest.ps1                 # Chạy Strategy Tester (-RestartIfRunning, -ReopenAfter)
    ├── parse_backtest_log.ps1           # Đọc Agent/Tester log (từ [EA_INIT] cuối) + HTML Report
    ├── reopen_mt5.ps1                   # Mở lại MT5 chế độ detached (Win32_Process.Create)
    └── qa_verify_repo.ps1               # Bộ QA tự động kiểm tra toàn bộ repo
```

---

## Chạy QA kiểm tra toàn bộ Repo

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\qa_verify_repo.ps1
```

Script QA tự động kiểm tra:
- Cú pháp 100% file PowerShell (`scripts/*.ps1`)
- Tính hợp lệ của tất cả file JSON (`templates/*.json`)
- Toàn bộ liên kết tương đối trong Markdown (`*.md`)
- Không rò rỉ đường dẫn cá nhân / số tài khoản
- Compile kiểm chứng **0 errors, 0 warnings** tất cả file `.mq5` (`templates/` & `examples/`) bằng `MetaEditor64.exe` nếu máy có sẵn MT5.

---

## License

Phát hành theo giấy phép [MIT](./LICENSE).
