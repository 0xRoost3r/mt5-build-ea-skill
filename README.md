<p align="center">
  <img src="./assets/hero-banner.png" alt="MT5 Build EA Skill — End-to-End AI Agent Pipeline for XAUUSD" width="100%" />
</p>

# MT5 Build EA Skill (`mt5-build-ea`)

[![Platform](https://img.shields.io/badge/Platform-Windows%20%7C%20MetaTrader%205-0078D6)](#)
[![Broker](https://img.shields.io/badge/Broker%20Priority-Exness%20XAUUSD-F5C518)](#)
[![Agent Skill](https://img.shields.io/badge/Agent%20Skill-Antigravity%20%7C%20Claude%20Code%20%7C%20Cursor-10B981)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

**Skill AI Agent giúp xây dựng Expert Advisor (EA) cho MetaTrader 5 trọn gói từ A–Z** — từ chọn MT5 Instance đang mở, viết code MQL5 tối ưu cho **XAUUSD sàn Exness**, biên dịch **0 errors / 0 warnings**, chạy **Smoke Backtest**, đọc log & report kiểm chứng logic thực tế, tự sửa lỗi cho đến tự động mở lại MT5 sau khi hoàn tất.

---

## Quy trình 7 bước khép kín

<p align="center">
  <img src="./assets/pipeline-demo.gif" alt="MT5 Build EA Skill — 7-Step Closed-Loop Pipeline Demo" width="100%" />
</p>

1. **Chọn MT5 Instance** — Ưu tiên bản MT5 đang mở đã đăng nhập sẵn để đồng bộ thông số symbol và dữ liệu lịch sử.
2. **Kết nối MCP MetaEditor & MetaTrader** — Hỗ trợ cả MCP server lẫn PowerShell CLI tự động.
3. **Viết code MQL5 chuẩn Exness XAUUSD** — Đầy đủ bảo vệ rủi ro, bảng HUB trực quan, đường giá trung bình và cảnh báo trước 1 giờ.
4. **Compile tự động** — Đảm bảo `0 errors, 0 warnings` trước khi chạy thử.
5. **Smoke Backtest ngắn hạn** — Kiểm tra nhanh trong 2–4 tuần gần nhất trên `XAUUSDm` / `XAUUSD`.
6. **Kiểm chứng Log & Report** — Đối chiếu số lệnh, chiều lệnh, lỗi runtime và hành vi chiến lược.
7. **Tự sửa lỗi & mở lại MT5** — Nếu sai logic sẽ tự quay lại bước 3; khi hoàn tất sẽ mở lại cửa sổ MT5 cho bạn.

---

## Tiêu chuẩn tích hợp sẵn trong mọi EA

- **Nhóm Input rõ ràng**: Sắp xếp khoa học bằng `input group` theo từng nhóm chức năng.
- **Tương thích Exness XAUUSD**: Tự nhận diện symbol (`XAUUSDm`/`XAUUSD`/`XAUUSDc`), 2–3 chữ số thập phân, filling mode (`FOK`/`IOC`), lọc spread và kiểm tra margin.
- **Chuẩn hóa Volume an toàn**: Làm tròn khối lượng chính xác theo `SYMBOL_VOLUME_MIN`, `MAX`, `STEP` với mọi mức số thập phân.
- **Không mất trạng thái khi đổi khung giờ / restart MT5**: Tự nhận diện vị thế mở mới nhất từ broker để tiếp tục đúng chu kỳ và tính đúng lot tiếp theo.
- **Cảnh báo trước 1 giờ (60 phút)**: Báo trước khi thị trường sắp đóng cửa và trước các tin **Economic Calendar HIGH impact**.
- **Bảng HUB trực quan & Đường AVG cho Grid**: Hiển thị trạng thái thời gian thực trên chart (tự ẩn khi backtest nhanh) và vẽ đường nét đứt mỏng `AVG BUY` / `AVG SELL` đối với EA dạng Grid/DCA.

---

## Yêu cầu

- **Windows** đã cài **MetaTrader 5** (có sẵn `MetaEditor64.exe` và tài khoản Exness Demo/Real đã đăng nhập).
- *(Tùy chọn)* **Node.js** & **Python (`uv`)** nếu bạn muốn kết nối thêm [MetaEditor MCP / MetaTrader MCP](./references/mcp_setup.md).

---

## Cài đặt & Sử dụng

### Antigravity
- **Workspace**: Clone repo hoặc copy vào `.agents/skills/mt5-build-ea/`.
- **Global**: Copy toàn bộ repo vào `~/.gemini/config/skills/mt5-build-ea/`.

### Claude Code / Cursor / Codex
- **Claude Code**: Copy vào `~/.claude/skills/mt5-build-ea/` hoặc `.claude/skills/mt5-build-ea/`.
- **Cursor / Codex**: Tham chiếu trực tiếp [SKILL.md](./SKILL.md).

### Ví dụ câu lệnh
> *"/mt5-build-ea viết bot DCA Martingale BUY cho XAUUSDm Exness, cách 1$ giảm mở 1 vị thế mới (anti nhảy cóc khi tuột 2–3$ hoặc giãn spread), tổng lưới lãi 3$ đóng hết và mở chu kỳ mới."*

---

## Thành phần chính

```text
mt5-build-ea-skill/
├── SKILL.md                        # Hướng dẫn quy trình 7 bước cho AI Agent
├── references/
│   ├── mcp_setup.md                # Hướng dẫn chọn MT5 & cài đặt MCP
│   ├── xauusd_exness_guide.md      # Quy chuẩn MQL5 cho XAUUSD trên Exness
│   └── backtest_verification.md    # Tiêu chí kiểm chứng & tra cứu lỗi MT5
├── templates/
│   ├── ea_template.mq5             # Khung EA mẫu đầy đủ HUB, cảnh báo & recovery
│   ├── tester.ini                  # Mẫu cấu hình Strategy Tester
│   └── mcp_config.json             # Mẫu cấu hình MCP MetaEditor & MT5
├── examples/
│   └── XAUUSD_DCAMartingaleBuy.mq5 # EA mẫu DCA Martingale BUY hoàn chỉnh
├── assets/
│   ├── hero-banner.png
│   └── pipeline-demo.gif
└── scripts/                        # Bộ script hỗ trợ tự động hóa trên Windows
```

---

## License

Phát hành theo giấy phép [MIT](./LICENSE).
