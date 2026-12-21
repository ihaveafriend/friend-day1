# Friend Day1 更新日志

本文档记录每个正式版本的功能变化，并同步 App Store / TestFlight 的简要发布说明。

## v0.2.1 — V1 TestFlight Build

- 默认语音改为云端 Groq Whisper Large v3 Turbo，后端地址 `https://day1.richlife.top`。
- Apple Speech 保留为断网或云端失败时的自动回退，也可在设置里改成仅离线。
- TestFlight 构建通过 GitHub Secret 注入访问令牌，仓库内默认空字符串，不提交真实密钥。
- 纯语音键盘继续使用暖金呼吸声波条，并可一键切回系统键盘。
- 配好 App Store 手动签名：Team `35CL48T7Q3`，四个可执行目标分别使用对应的 App Store 描述文件。

### App Store / TestFlight 发布说明

Friend Day1 V1：默认云端语音识别，断网自动回退系统听写。纯语音键盘、暖金声波条，打开即可连接官方后端。

## v0.2

Day 1 单任务专注伴侣：主界面、键盘顶栏、整点提醒和 Apple Watch 都围绕「此刻唯一一件事」。

### 功能

- Day 1 单任务专注：未完成任务按优先级与表格行序选出当前一条；跳过会排到同一优先级末尾。
- 纯语音输入键盘：去掉 26 键字母区，中央为按住/点击说话；底部保留暖金晨光声波条。
- 一键切回系统键盘：左下角地球键调用系统输入法切换，方便回到拼音、英文、数字或手写。
- Apple Watch 抬腕打卡：手表只显示当前短标题、圆形完成键和语音速记；并提供表盘单任务组件。
- 整点提醒：`08:00–23:00` 每小时一条时效性横幅，可直接完成；`00:00–08:00` 夜间静音。
- 语音分层：免费档使用 Apple Speech；Pro 档走 VPS 转发 Groq Whisper，并可切换 Deepgram / 阿里云百炼。
- Google 表格自带任务源：默认识别老板任务总表；语音速记写入个人记忆库，主动记任务才写入表格。

### App Store / TestFlight 发布说明

Friend Day1 V0.2：一次只做一件事。纯语音键盘、暖金声波条、一键切回系统键盘；Apple Watch 抬腕即可打卡；整点提醒，夜间自动静音。

## v0.1 — 初始原型与架构定型

- 定名 Friend Day1，定位为随身 AI 单任务执行与语音记忆伴侣。
- 确定 iPhone 主 App、键盘扩展、Apple Watch 与轻量 VPS 中转架构。
- 确定无实体 Mac 的云编译路线：XcodeGen + GitHub Actions / Xcode Cloud + TestFlight。
- 确定免费 Apple Speech 与 Pro 云端语音分层，以及日常输入用完即弃、主动记忆可查可删的数据原则。

### App Store / TestFlight 发布说明

Friend Day1 V0.1：内部原型，用于确认单任务、语音输入与手表入口的整体架构。
