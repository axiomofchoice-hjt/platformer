# 工作区约定

## 用户原话记录

- 用户每提一个新要求、反馈或决定，当轮结束前把这句原话追加到 `USER_NOTES.md` 末尾，并在 `## 日期` 标题下按 `- HH:MM 原话` 记一条。
- 只记与游戏设计有关的内容：玩法、操作、跳跃手感、镜头、场景、美术与动画、界面与设备适配、命名。技术选型与工具、实现过程、代码审查之类的流程、助手解释都不记。
- 保留原话，不改写、不润色、不合并；旧条目不要回头修改。
- 用户一次说了几件独立的事，就拆成几条分别记，仍用原话。
- 针对记录本身的话不记：要求删条目、改条目、「这条不记」之类，照做即可，不进 `USER_NOTES.md`。

## 本机渲染验证（先看这条）

- 这台手机 Ubuntu（proot、没有可用 GPU）里，Chromium 能创建 WebGL2 上下文，但着色器校验失败（`VALIDATE_STATUS false`、`OES_packed_depth_stencil` 之类的报错），**截图里的 3D 画面永远是一片白，只有 HUD 和面板正常**。这是环境限制，不是游戏 bug。
- 已试过 headless shell、完整 Chromium、`xvfb-run` 加 `--use-gl=desktop`、`--use-angle=swiftshader`，结果都一样。**不要再用截图验证画面、颜色、模型、光照**，会白花时间。
- 本机能做的验证：`npm run build`（类型 + 打包）；开发模式下的 `window.__platformer`（`state()` / `teleport()` / `gotoLevel()`，只在 DEV 暴露）读坐标、速度、落地、检查点、碎平台状态；Playwright 只用来截 UI（菜单、HUD、暂停、结算）和验证按钮流程。
- 可用的截图流程：`xvfb-run -a node <script>`，`chromium.launch({ executablePath: '/root/.cache/ms-playwright/chromium-1259/chrome-linux-arm64/chrome', headless: false, args: ['--no-sandbox', '--use-gl=desktop', '--disable-dev-shm-usage'] })`。Playwright 是 `npm i --no-save playwright` 临时装的，不在 `package.json` 里，换机器要重装。
- 画面相关的改动，写完直接让用户在手机上看，别在截图里反复找原因。
