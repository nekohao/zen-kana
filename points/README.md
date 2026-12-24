# 小世界 · points

从这里定位文件，不在根目录堆放新模块、日期报告或测试输出。修改前阅读 [AGENTS.md](AGENTS.md)。

| 目录或文件 | 职责 |
| --- | --- |
| src/ | 页面、业务模块、样式、启动和更新源码 |
| scripts/ | 构建、SQL 生成、仓库校验与提交钩子 |
| docs/DEVELOPMENT.md | 当前开发、验证、发布与稳定性要求 |
| docs/PRODUCT.md | 小世界、转盘、减脂与权限规则 |
| tests/ | 可复现回归测试、数据库夹具与小世界本地预览 |
| assets/、images/、ICON/、vendor/ | 发布资源、图标和固定依赖 |
| sql-backup/ | 当前结构数据与原始只读参考 |
| schema-full.sql | 最新完整结构与逻辑基线 |
| schema-increment.sql | 清空上次内容后，仅包含本次数据库改动的执行入口 |

发布地址和运行资源路径保持不变。index.html、sw.js、version.json 由构建生成，不手工修改。

当前构建仅加载小世界。原家庭模块不再打包，保留历史数据。积分仅兑换转盘机会。默认概率与升级规则见 docs/PRODUCT.md。

## 常用命令

- 转盘与手机布局验证：node points/tests/play-ui.test.mjs <Playwright 入口> <Chrome 路径>，自动启动独立演示服务

- 构建：node points/scripts/build.mjs
- 仓库检查：node points/scripts/check-repo.mjs
- 暂存检查：node points/scripts/check-repo.mjs --staged
- SQL 生成与检查：python points/scripts/build-sql-backup.py；同命令加 --check
- 资源校验：node points/tests/release-artifacts.test.mjs
- 通知内容与跳转验证：node points/tests/notification-presentation.test.mjs
- 待办分页、权限与撤回验证：node points/tests/todos.test.mjs
- 通知中心界面验证：points/tests/todos-ui.test.mjs（本地预览与 Playwright）
- 本地预览：node points/tests/family-preview.mjs
- 公共框架验证：points/tests/shared-shell.test.mjs（本地预览与 Playwright，检查三个主题的设置、通知中心及旧链接回退）
- 设备列表滚动验证：points/tests/device-list-ui.test.mjs（本地预览与 Playwright，逐帧检查展开、收起、延迟和失败时的位置）

本地提交钩子使用 points/scripts/hooks；GitHub 检查复核目录、文档、SQL 和构建资源。

数据库变更必须同步两个 SQL 和 current-schema.json，并在同次提交一起 push。每次新数据库改动覆盖上次增量，只保留本次 SQL；基线由 current-schema.json 的 increment.base_commit 标明，必要的数据迁移由 increment.data_sql 维护。生成命令同时生成全量和本次差异，--check 同时校验两个入口。全量用于结构核对或具备平台依赖的新环境恢复，不能当作已有数据库的重复升级脚本。“最新”表示与代码一致，不代表线上已执行。

截图、压缩包、调试日志和旧版本报告只留本地或 Git 历史。旧文件不能因“看起来多”就删除；兼容资源按登记与保留窗口审核。
