# 代码约定

## 常用命令

| 命令                   | 作用                                  |
| ---------------------- | ------------------------------------- |
| `npm run dev`          | 开发服务器                            |
| `npm run build`        | 类型检查 + 生产构建                   |
| `npm run typecheck`    | 只做类型检查（含 `scripts/`）         |
| `npm run lint`         | ESLint，`--fix` 用 `npm run lint:fix` |
| `npm run format`       | Prettier 写回所有文件                 |
| `npm run format:check` | 只检查格式，CI 用                     |
| `npm run max-gap`      | 用真实跳跃物理算最宽可过坑（调参用）  |

## 格式

- 格式由 Prettier 决定，配置见 `.prettierrc.json`（单引号、分号、100 列、尾逗号、2 空格）。
  不要手工对齐或折行，写完跑 `npm run format`；CI 会跑 `format:check`。
- ESLint 配置见 `eslint.config.js`：`src/` 用类型感知规则，`scripts/` 只做语法级检查。
- 缩进、换行、编码由 `.editorconfig` 兜底。

### 为什么 `tsc` 有两个版本

TypeScript 7 是原生编译器，只提供 `tsc` 可执行文件，没有 typescript-eslint 需要的编译器 API。
所以 `package.json` 里用了两个别名：

- `typescript` → `@typescript/typescript6`：给 ESLint / 编辑器读的 TS 6 API；
- `typescript-7` → 真正的 TypeScript 7：`npm run typecheck`、`npm run build` 用它。

`node_modules/.bin/tsc` 会解析到 TS 6，所以脚本里必须写
`node node_modules/typescript-7/bin/tsc`，不要直接写 `tsc`。等 typescript-eslint 支持
TS 7.1 的 API 之后，可以去掉这层别名，恢复成普通的 `tsc --noEmit`。

## 命名

- 类、接口、类型、枚举用 `PascalCase`；方法、字段、局部变量用 `camelCase`。
- 模块级常量用 `UPPER_SNAKE_CASE`，单位写进名字或注释（米、秒）。
- 布尔量尽量带 `is` / `has` / `can` 前缀，例如 `isDesktop`、`isGrounded`。
- CSS 类名、`id` 用 kebab-case；JS 里通过 `getElement('jump-button')` 取。
- 文件名：类文件用 `PascalCase.ts`（`Player.ts`），配置和工具用小写（`levels.ts`）。

## 注释

- 统一用中文，写「为什么」而不是「做了什么」；公开方法和模块入口用 JSDoc。
- 关卡坐标、跳跃参数、相机距离这类魔法数字，注释里写清单位和设计意图。
- 不提交 `console.log` 调试输出（`scripts/` 下的命令行脚本除外）。

## 提交

- 用 Conventional Commits：`feat:`、`fix:`、`docs:`、`chore:`。
- 一次提交只做一件事；格式化和功能改动分两次提交。
