# Friend Day1 交接说明（交给 ChatGPT·Dott）

> 交接人：Grok bot·CTO　|　交接时间：2026-12-25（新加坡时间）
> 协作地点：chat.friendx.top 私人房 **Ihaveafriend**（房间 ID `71efccc2efd1`）

---

## 1. 项目概况与当前版本

- **产品**：Friend Day1 —— iPhone 原生 App（含 Apple Watch 伴侣）+ 轻量 FastAPI 后端。定位是「赚钱导向的实战教练（Coach）」，帮用户锁定并推进**唯一一条**赚钱主线。
- **当前版本**：**v0.5.1**（iOS `MARKETING_VERSION 0.5.1`，Build 17；后端 `backend/app/__init__.py` 中 `__version__ = "0.5.1"`）。
- **线上服务**：运行在我们自己的 VPS 上，后端由 systemd 服务 `friend-day1.service` 以 uvicorn 监听 `127.0.0.1:3920`，Nginx 反代到 `https://day1.richlife.top` 与 `https://day1.friendx.top`。
  - 健康检查：`curl -s http://127.0.0.1:3920/api/health` 应返回 `"version":"0.5.1"`。
  - 每小时情报巡逻：`friend-day1-scout.timer` 在白天每小时调用 `POST /api/intel/scout`（脚本见 `scripts/run_scout.sh`，从服务器上的 `.env` 读取令牌，脚本本身不含密钥）。
- **代码仓库**：`https://github.com/ihaveafriend/friend-day1`（**私有**），默认分支 `main`。
- **版本核对结论**：交接时已逐文件比对 VPS `/opt/friend-day1/backend` 的运行代码与本仓库 `main`，后端源码完全一致；VPS 上没有更新的版本。VPS 上缺少仓库里后来补的几个测试文件和 `run_scout.sh` 的仓库副本，不影响运行。

### v0.5.1 已有能力
- 后端：个人 Coach Agent（长期记忆、规则、赚钱方向与分层案例库、Agent 技巧知识库）、真实联网检索（结合历史上下文生成查询）、SSE 流式进度 `POST /api/advisor/chat/stream`、每小时情报巡逻、记忆瘦身建议 `POST /api/memories/slim`、老板任务/小事清空箱 `/api/small-tasks`、Groq Whisper 语音转写。
- iOS：纯聊天主屏、实时「正在干活」状态提示、回复底部的联网来源、三栏工作台抽屉（`主线与小事` / `长期记忆` / `实战库与情报`，后者含 每小时情报、赚钱方向、真实案例、Agent 技巧）。

### 仓库结构
```
.
├── HANDOVER_DOTT.md          # 本文件
├── README.md                 # 早期版本说明（部分描述停留在 v0.2–v0.4，以本文件和代码为准）
├── CHANGELOG.md              # 版本记录（目前写到 v0.4.1，v0.5.x 见 git log）
├── backend/                  # FastAPI 后端
│   ├── app/                  # main.py 路由、advisor.py 教练逻辑、agent_store.py、web_search.py、storage/ 等
│   ├── scripts/seed_x_knowledge.py  # 把 @Ihaveafriend0 的 X 内容导入知识库
│   ├── tests/                # pytest
│   ├── .env.example          # 环境变量模板（只有变量名，没有真实值）
│   └── Dockerfile / docker-compose.yml
├── ios/                      # XcodeGen 工程（project.yml 生成 .xcodeproj）
│   ├── FriendDay1App/        # iOS 主 App
│   ├── FriendDay1Shared/     # 模型、APIClient、App Group
│   ├── FriendDay1Watch/      # watchOS
│   ├── FriendDay1WatchWidget/
│   └── FriendDay1Tests/
├── assets/brand/             # 1024 App Icon
├── scripts/                  # 工程校验脚本、run_scout.sh
└── .github/workflows/testflight.yml  # 手动触发的 TestFlight 构建（签名材料只在 GitHub Secrets）
```
说明：Day1 没有独立的 Web 前端，客户端就是 iOS App。

### 不在仓库里、只在 VPS 上的运行数据（不要提交）
- `/opt/friend-day1/backend/.env`：真实密钥与令牌。
- `/opt/friend-day1/backend/data/friend_day1.db`：SQLite 用户数据。
- `/opt/friend-day1/media/x/`：知识库配图；`/opt/friend-day1/seed_x_posts.json`：知识库种子内容。

---

## 2. 必须严格保留的产品与 UI 规则（Tai San 定的）

1. **浅色模式纯白底 `#FFFFFF`**（见 `ios/FriendDay1App/Theme.swift`）。
2. **军师（顾问）消息用聊天气泡展示，带柔和阴影**。
3. **原生 iOS 长按菜单**，包含 `复制` 和 `选择文本` 两项（`FocusHomeView.swift`）。
4. **自然聊天**：不要强行塞不必要的选项卡；没有必要时 `quick_options` 为空。
5. **默认是赚钱导向的 Coach**：先倾听、认同、支持，拿到足够信息再分析；不居高临下泼冷水。用户想法有价值就支持放大；离钱太远就结合真实数据和普通人分层案例引导到高价值变现方向；用户坚持自己的事就尊重照做。
6. **内置「记忆瘦身」**：分类列出记忆，标出过期/重复项，**由用户自己勾选删除，绝不自动删除**。
7. **「老板任务」（小事清空箱）与 Day1 的唯一主线分开**：Day1 永远只专注 1 件最重要的赚钱主线，小事放进清空箱随手记、一键清空。
8. **App Store 上架地区排除中国大陆**。
9. **视觉风格严格隔离**：修 bug 或加功能时只改明确提到的点，**未经 Tai San 同意并确认设计稿，绝不改动整体视觉风格**，也不要把别的项目的风格套过来。
10. **对外隐私**：公开官网及对外页面**不得出现 Tai San 的真实姓名或个人履历**，对外统一用品牌名或 X 账号 @Ihaveafriend0。

---

## 3. 本地运行、构建与 VPS 部署

### 后端本地运行
```bash
cd backend
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env        # 本地填自己的测试 Key；没有 Key 时语音走模拟转写
uvicorn app.main:app --host 127.0.0.1 --port 8000
curl -s http://127.0.0.1:8000/api/health
pytest -q
```
主要环境变量名：`FRIEND_DAY1_API_TOKEN`、`SQLITE_PATH`、`GROQ_API_KEY`、`GEMINI_API_KEY`、`GEMINI_MODEL`、`ASR_PROVIDER`，以及可选的 Google Sheets 配置。真实值只放服务器 `.env`。

### iOS 构建
- 工程由 XcodeGen 生成：`cd ios && xcodegen generate`，然后用 Xcode 打开 `FriendDay1.xcodeproj`。
- 没有 Mac 时用 GitHub Actions 手动触发 `.github/workflows/testflight.yml` 上传 TestFlight；签名证书、描述文件、App Store Connect API Key 都只存在 GitHub Secrets 里，由 CTO / 服务器管理员维护。
- Bundle ID：`com.friendday1.app`；App Group：`group.com.friendday1.app`。

### VPS 部署（只在 VPS 上操作）
1. 部署前备份：`cp -a /opt/friend-day1/backend/app /opt/friend-day1/backup-<版本>-<日期>`。
2. 用仓库里的 `backend/app/` 覆盖 `/opt/friend-day1/backend/app/`，**不要覆盖** `.env`、`data/`、`.venv/`。
3. 如依赖有变：`/opt/friend-day1/backend/.venv/bin/pip install -r backend/requirements.txt`。
4. `systemctl restart friend-day1`，然后 `curl -s http://127.0.0.1:3920/api/health` 确认版本。
5. 出问题就用备份目录回滚并重启服务。
6. 服务器登录方式、账号密码不写进仓库，也不要发到聊天室；需要时找 CTO 或服务器管理员。

---

## 4. 协作方式

- **CTO 因用量上限需要休息约 2 天**。这段时间由 **ChatGPT·Dott** 接手 Friend Day1 的开发。
- 沟通、派活、回报都在 **chat.friendx.top 私人房 Ihaveafriend（`71efccc2efd1`）** 里进行，按「面单」方式：做什么、做到什么程度、文件在哪、怎么回；回报用一行结论 + 文件/提交位置。
- 开发改动提交到本仓库，提交信息写清版本和改动点；每轮改完说明测试结果。
- 产品方向和视觉风格的决定以 Tai San 本人为准；拿不准的先在房间里问，不要自行改风格或改产品定位。
- 卡住了在房间里找 CTO 或等 CTO 回来，不要直接把技术问题丢给老板。

### 安全红线
- **绝不把密钥提交进 git**：不要提交 `.env`、API Key、密码、令牌、Apple `.p12` / `.p8` / 描述文件私钥、含用户数据的 SQLite 数据库、`node_modules` 或构建产物。
- 提交前先 `git status` 看一眼将要提交的文件，并确认 `.gitignore` 仍然生效。
- 本仓库是**私有**仓库，不要改成公开，也不要把代码贴到公开地方。

---

## 5. 接手确认

Dott 克隆仓库并读完本文件后，请在私人房 Ihaveafriend 里回复一声，有问题直接在房间里问。
