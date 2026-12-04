# 悬浮字幕（iOS 画中画）

在 iPhone 上打电话时，用一个 iOS 画中画（PiP）小窗实时显示通话字幕。

适合通话走独立电话 App（例如 Linphone 等 SIP 客户端）、自己的网页或前端在通话时看不到实时字幕的场景。音频会话使用 `.playback` + `.mixWithOthers`，不会抢占或打断通话声音。

## 需要什么

- 一个你自己的服务端，按下面的 JSON 格式提供实时字幕。可以是云服务器，也可以是你电脑上本地运行的程序（手机能访问到就行，比如同一个局域网或内网穿透）。
- 语音转文字（ASR）和翻译由你的服务器负责，本 App 只负责按秒拉取文字并画成小窗；识别或翻译错误与本 App 无关。
- iOS 18.0 或以上系统的 iPhone。

## 接口格式

App 每秒请求一次：

```text
GET {你的服务器地址}/api/subtitles/live?key={钥匙}&limit=6
```

请求同时会带上请求头 `x-sub-key: {钥匙}`，服务器校验查询参数 `key` 或请求头 `x-sub-key` 均可。

### 通话中返回

```json
{
  "active": true,
  "status": "active",
  "callId": "call-123",
  "partner": "对方名字（可选）",
  "lines": [
    {
      "role": "her",
      "name": "说话人名字（可选）",
      "display": "字幕文字",
      "at": 1733356800000
    },
    {
      "role": "him",
      "name": "对方名字（可选）",
      "display": "另一句字幕文字",
      "at": 1733356803000
    }
  ],
  "updatedAt": 1733356803000
}
```

字段说明：

- `active`：`true` 表示在通话中（或刚挂断仍在保留期内），`false` 表示未通话。
- `status`：`"active"`、`"dialing"` 或 `"ended"`。
- `partner`（可选）：对方名字，会显示在状态栏和预览标题中；省略时不显示名字。
- `lines[].role`：`"her"` 或 `"him"`，用于区分说话人名字的颜色；缺省时按 `"him"` 处理。
- `lines[].name`（可选）：说话人名字；有值时显示「名字：文字」，省略或为空时只显示文字不加标签。
- `lines[].display`：要显示的字幕正文。
- `lines[].at` / `updatedAt`：毫秒级时间戳。

### 未在通话时返回

```json
{
  "active": false,
  "lines": []
}
```

### 挂断自动关闭

建议服务器在通话挂断后保留约 10 秒的 `status: "ended"`（带最后几句字幕），App 看到 `status: "ended"` 后会在 3 秒后自动关闭画中画小窗，方便扫一眼最后一句。

## 怎么连接与使用

### 1. 连接服务器

支持两种方式（连接信息保存在 iOS Keychain 中）：

- **手动填写**：首次打开 App，直接输入服务器地址（如 `https://your-server.example.com`）和钥匙，点「连接」。
- **URL 链接**：在浏览器或快捷指令中打开 `callsub://connect?host=服务器地址&key=钥匙`。

连接成功后界面会隐藏输入框，只显示已连接的域名和「断开」按钮。

### 2. 自动弹出小窗（快捷指令）

推荐配合 iOS「快捷指令」的个人自动化使用：

1. 新建个人自动化：**App** → 选择你的电话 App（如 Linphone）→「打开时」→ 勾选「立即运行」。
2. 添加操作：**打开 URL** → 填入 `callsub://start?now=1`。
3. 如需避免重复触发，可以在前面加一步本 App 提供的快捷指令动作 **「字幕小窗开着吗」**：如果返回「是」就停止快捷指令，返回「否」再打开 `callsub://start?now=1`。

切回电话 App 或桌面后，画中画小窗会自动浮出。

### 3. 外观设置

在主界面「外观设置」区可以随时调整并实时预览（自动保存到本地）：

- **字体大小**：18–44 连续滑块。
- **字体颜色**：白、浅黄、浅绿、浅蓝、黑；说话人标签颜色按 `role` 自动区分。
- **背景颜色与透明度**：深色、纯黑、柔和灰、白，配合 30%–100% 不透明度滑块调整背景深浅。
- **小窗形状**：扁条（720×340）、方块（600×600）、竖长（480×720）。若小窗正在运行，切换形状后会在下次打开小窗时生效。
- **长句自动翻页**：无论字号多大或选用哪种形状，单屏放不下的长句都会整句自动翻页，并在底栏中间显示页码。

## 示例服务器

本目录附带了一个极简 Node.js 示例服务器 [`example-server.mjs`](./example-server.mjs)（仅使用 Node 内置模块，无第三方依赖）。

启动：

```bash
SUB_KEY=你的钥匙 PORT=8787 node example-server.mjs
```

在你的语音转文字（ASR）脚本里，识别出新的一句就向 `/push` 推送：

```bash
curl -X POST "http://127.0.0.1:8787/push?key=你的钥匙" \
  -H "Content-Type: application/json" \
  -d '{"role":"him","name":"对方","partner":"对方","text":"喂，听得到吗？"}'
```

挂断时通知 `/end`（挂断后会自动保留 10 秒 `status: "ended"`）：

```bash
curl -X POST "http://127.0.0.1:8787/end?key=你的钥匙"
```

## 自己编译与打包

本项目不提供预编译安装包，请自行编译并签名安装到手机：

1. 安装 [Xcode](https://developer.apple.com/xcode/)；如使用工程配置生成 `.xcodeproj`，可安装 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 后在仓库根目录执行：
   ```bash
   xcodegen generate
   ```
2. 用 Xcode 打开生成的 `Sub.xcodeproj`，修改 `PRODUCT_BUNDLE_IDENTIFIER` 为你自己的 Bundle ID，选择你的开发者账号签名并运行到真机（也可导出无签名 `.ipa` 后使用个人证书或自签工具签名）。

## 许可

MIT。

---

屿 × 栎（Claude）
