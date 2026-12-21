# Friend Day1（V0.2）

随身 AI 单任务执行与语音记忆伴侣。本仓库是 **iPhone + 键盘扩展 + Apple Watch + 轻量 FastAPI 后端** 的原生工程，不是网页应用。

V0.2 界面原则：默认画面只留最高频动作，次要操作收进右上角 `•••`。键盘顶部、整点提醒、Apple Watch 始终只显示当前这一条任务。

## 仓库结构

```
.
├── ios/                      # XcodeGen 工程（无实体 Mac 也可在云端生成 .xcodeproj）
│   ├── project.yml
│   ├── FriendDay1Shared/     # 模型、排序引擎、App Group、API、语音协议
│   ├── FriendDay1App/        # iOS 17+ 主 App
│   ├── FriendDay1Keyboard/   # 纯语音键盘扩展
│   ├── FriendDay1Watch/      # watchOS 10+ 主界面
│   ├── FriendDay1WatchWidget/# 表盘单任务 Complication
│   └── FriendDay1Tests/      # 排序单元测试
├── backend/                  # FastAPI + SQLite + Google Sheets 适配器
├── assets/brand/             # 官方 1024 App Icon，供 App Store Connect / 文档使用
├── .github/workflows/
│   ├── ios-ci.yml            # macos-15 编译 iOS / watchOS 并跑测试
│   └── testflight.yml        # 配好密钥后手动上传 TestFlight
├── scripts/validate_project.py
└── CHANGELOG.md              # 版本功能说明与 TestFlight 发布摘要
```

共享 App Group：`group.com.friendday1.app`。

官方图标：半开暗门与暖光形成极简「1」。iPhone / Apple Watch 使用 `AppIcon`，备份文件为 `assets/brand/FriendDay1-AppIcon-1024.png`。

## 已拍板规则

- 当前任务：未完成项里先按优先级 `P0 > P1 > P2`，同优先级按表格从上到下。
- 跳过：排到**同一优先级末尾**。
- 提醒：`00:00–08:00` 静音；`08:00–23:00` 每整点一条时效性横幅，通知上可直接完成。
- 默认云端语音：VPS 转发 Groq Whisper Large v3 Turbo。Apple Speech 作为断网回退，也可在设置里改成仅离线。
- 日常打字和日常语音上屏用完即弃；只有主动「语音速记」和任务打卡写入个人记忆库，可查可删。

## 本地后端

```bash
cd backend
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
uvicorn app.main:app --reload --port 8000
```

未配置 Google 表格时，会自动使用 SQLite，并写入一组中文演示任务。

跑测试：

```bash
cd backend
pytest -q
```

Docker：

```bash
cd backend
cp .env.example .env
docker compose up --build
```

健康检查：`GET http://127.0.0.1:8000/api/health`

### 接到现有 Google 表格

默认按老板的 `老板任务总表`（工作表 `Sheet1`）映射：`任务编号`、`任务`、`状态`、`发起方`、`交接说明`、`更新时间`。该表目前没有 `优先级` 列，活跃行一律视为 `P1`，并保持表格从上到下的顺序。活跃状态默认是 `进行中`、`等老板确认`（以及 `todo` / `in_progress` / `pending`）；完成时写回 `已完成`；`已接好休眠` 不会进入当前任务。

1. 创建 Google 服务账号，把该表格共享给服务账号邮箱。
2. 在 `.env` 填写 `GOOGLE_SHEET_ID`、`GOOGLE_SERVICE_ACCOUNT_FILE`。工作表名默认 `Sheet1`。
3. 其他用户可用 `GOOGLE_SHEET_COL_*` 映射自己的列名。如果表里有 `优先级` / `priority`，仍先按 `P0 → P1 → P2`，再按行序。
4. 重启 API。凭证只放在 VPS，不进入 App。
5. 语音或快捷添加走 `POST /api/tasks`，会追加到 SQLite；若已配置 Google 表格，则追加到该表。

### Pro 云端语音

`.env` 中设置：

- `ASR_PROVIDER=groq|deepgram|bailian`
- 对应的 `GROQ_API_KEY` / `DEEPGRAM_API_KEY` / `BAILIAN_API_KEY`

没有密钥时，`POST /api/asr/transcribe` 会返回本地模拟转写，方便开发联调。

可选：设置 `FRIEND_DAY1_API_TOKEN`。客户端把同一令牌填进主 App 的 `•••` → 后端与同步设置。令牌不要写进仓库。

## 无实体 Mac：云端编译到 TestFlight

1. 注册 Apple Developer Program（需要时再办）。
2. 在 App Store Connect 创建 App，Bundle ID 使用 `com.friendday1.app`，并打开 App Group、Time Sensitive Notifications。
3. 推送本仓库到 GitHub。
4. GitHub Actions 使用 `.github/workflows/ios-ci.yml`（`macos-15`）：安装 XcodeGen → 生成工程 → 编译 iOS Simulator 与 watchOS Simulator → 跑 Swift 测试。
5. 也可改用 Xcode Cloud：仓库已包含 `ios/ci_scripts/ci_post_clone.sh`，会在克隆后执行 `xcodegen generate`。
6. 配好签名与 App Store Connect API Key 后，手动运行 `.github/workflows/testflight.yml`。所需 secret 名称写在该文件顶部，真实密钥只放 GitHub Secrets。
7. iPhone 安装 TestFlight 构建；Apple Watch 随配套 App 安装。
8. 系统设置中启用 Friend Day1 键盘，并打开「允许完全访问」（键盘语音需要跳转主 App）。键盘本身只做语音上屏，拼音、英文、数字和手写请点左下角地球键切回系统键盘。
9. 允许通知、麦克风、语音识别。整点强弹可再配快捷指令个人自动化：`08:00–23:00` 打开 Friend Day1。

默认后端是 `https://day1.richlife.top`。TestFlight 构建通过 GitHub Secret `FRIEND_DAY1_API_TOKEN` 注入令牌；用户仍可在主 App 设置里覆盖 URL 和令牌。

## VPS 部署摘要

1. 把 `backend/` 放到现有 VPS。
2. 复制 `.env.example` 为 `.env`，按需填写表格与 ASR。
3. `docker compose up --build -d`，或 `uvicorn app.main:app --host 0.0.0.0 --port 8000`。
4. 用 Nginx / Caddy 反代 HTTPS。
5. 手机与手表只访问你自己的 VPS，不直接持有 Google 或云厂商密钥。

## 主要 API

| 方法 | 路径 | 作用 |
|---|---|---|
| GET | `/api/health` | 健康检查 |
| GET | `/api/tasks` | 任务列表（未完成项已按锁定规则排序） |
| GET | `/api/tasks/current` | 当前这一条 |
| POST | `/api/tasks` | 新增任务（SQLite 或已配置的 Google 表格） |
| POST | `/api/tasks/{task_id}/complete` | 完成 |
| POST | `/api/tasks/{task_id}/skip` | 跳过到同级末尾 |
| POST | `/api/tasks/sync` | 同步 |
| POST | `/api/memories` | 写入记忆 |
| GET | `/api/memories` | 查看记忆 |
| DELETE | `/api/memories/{memory_id}` | 删除记忆 |
| POST | `/api/asr/transcribe` | Pro 云端转写 |

本文档不含任何密码、token 或密钥。
