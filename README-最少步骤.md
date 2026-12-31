# 股票量化 iPhone 独立 App（免费、不上架、SideStore 续签）

独立 App，不连空间：自选、模拟账户、回测、消息面都在 App 里，
数据存手机本地（和空间不互通，各一份）。免费延迟行情（报价腾讯/新浪双源互备交叉验证，价差容忍 max(0.01元, 两源较低价×0.1%) 同股票空间、不用均价作基准，异常高价不放宽容忍；
东财第三源只诊断不裁决，冲突仍暂停信号/模拟成交；单源过全校验才可触发，缓存只供显示；
国际/两市成交额/板块走新浪专题，快讯/公告/龙虎榜/解禁/日K走东财专题，与股票空间同口径），
盘中打开每分钟只自动刷新报价（专题下拉/手动刷新，避免限频）。
本人研究试用、延迟数据，许可未确认/未获书面授权，不声称已授权；
仅供研究学习，不构成投资建议，不连真实账户，不对外分发原始行情。

免费签名硬限制（苹果定的）：7 天过期要续签；同一免费 Apple ID 最多 3 个自签 App
（SideStore 占 1 个、股票量化占 1 个）。过期没续上 App 打不开，数据不丢，续上恢复。
每位使用者都要各自续签，服务器/作者替不了。

## 现在卡在哪（只差你配合一步）

本机是 Linux、没有 Xcode，GitHub 也未登录，打不出 IPA。
工程已备好（本文件夹），用 GitHub Actions 免费 macOS 自动打未签名 IPA，
再由 SideStore 用你自己的 Apple ID 签名安装。

**你要配合的一步：注册/登录一个免费 GitHub 账号，把本文件夹推上去**
（或把账号准备好，Muse 带你推）。之后每次推新版打 tag，自动出 IPA 并发 Release，
SideStore 更新源自动看到新版。Apple ID 密码只在你自己设备输入，绝不发聊天。

⚠️ 现状提醒（2026-12-30 查）：SideStore 依赖的 LocalDevVPN 已下架，新装改 WireGuard；
且 12 月底苹果改登录服务，SideStore 自身登录可能失败、官方暂无修复版。
iloader 新版能装 SideStore，但装完登录若失败，要等 SideStore 更新或改 AltStore 续签。

## 首次安装（一次性，约 15 分钟）

### 电脑（Windows，只做一次）
1. 装苹果官网 iTunes（要驱动，不要微软商店版）。
2. 下载 iloader（Windows 版，官方渠道），打开。
3. iPhone 数据线连电脑，解锁点「信任」。
4. iloader 里登录你自己的 Apple ID（只进苹果），选 iPhone，点 Install SideStore。
   iloader 会同时放入 pairing file（手机自续签靠它，不要外传这个文件）。

### iPhone（只做一次）
1. 设置 → 通用 → VPN 与设备管理 → 点你的 Apple ID → 信任。
2. 设置 → 隐私与安全性 → 开发者模式 → 打开（会重启一次）。
3. App Store 装 WireGuard（免费）。SideStore → Settings → User Customizations →
   Export WireGuard Config 存到文件；WireGuard 里 + → 从文件创建 → 选 SideStore.conf →
   允许 VPN 配置 → 打开隧道；回 SideStore 打开 EMProxy (WireGuard) Server。
   （若你以前下过 LocalDevVPN，可从已购里装回，直接 Connect，跳过 WireGuard。）
4. 打开 SideStore，登录同一 Apple ID。
5. 加更新源：SideStore → Sources → + → 粘贴更新源地址（见下）→ 装「股票量化」。
   或把 GuPiao-unsigned.ipa 传到手机，SideStore → My Apps → + 选 IPA 安装。

## 续签（每 7 天内，手机自己续，不用电脑）
1. 连家里 Wi-Fi。
2. 打开 WireGuard 的 SideStore 隧道（本地回环，不走外网、不费流量，但占 VPN 位，
   续签几分钟，续完关掉再用你平时 VPN）。
3. 打开 SideStore → My Apps → Refresh All。看到剩余天数回到 7 天即可。
4. iOS 大更新后若续签报 pairing 错误：连一次电脑，iloader 重新 Place pairing file。

## 双源边界用例与测试门禁（维护者）
`ios/Tests/QuoteValidationBoundaryTests.swift` 共 22 个用例（语义不变），
`ios/Tests/TopicParserTests.swift` 共 14 个专题解析用例（新浪国际/成交额/板块、数据中心参数、
北京时间、估值/ROE、备份校验、模拟费用），合计 36 个，覆盖价差容忍临界（max(0.01元, 两源较低价×0.1%)，不用均价）、
第三源诊断仍暂停、单源全校验、缓存不算一源、时间/停牌/过期临界，以及新鲜度分开同组边界
（滞后 179/180 秒可触发、181/900 秒只展示、901 秒拦截）。
`.github/workflows/build-ipa.yml` 已设测试门禁：生成工程后先在 macos-latest 上动态挑一台
实际可用的 iPhone 模拟器（不写死机型）跑 `GuPiaoTests`，**测试失败就停，
不会打包 IPA、不会上传 artifact、不会发 Release**；只有测试通过才继续打包，
打 tag 时才发 Release。本地 Linux 无 Xcode 跑不了，不能把静态检查当测试通过；
以 GitHub Actions 那次运行的测试结果为准，失败时看上传的 `GuPiao-test-results`。

## v1.4.2 相对 v1.4.1 上传 GitHub 清单（照此覆盖上传）
版本号：`MARKETING_VERSION 1.4.2`、`CURRENT_PROJECT_VERSION 9`，不要再改。
修复东财专题真机拉取失败（资金面与情绪等）并全页审计；本地数据模型与备份格式不变，
报价双源校验与原 22 个测试语义不变。

- 必改：`ios/App/QuoteService.swift`（国际/成交额/板块改新浪；数据中心补 source/client、
  Referer、HTTP 状态、超时、800ms 限频；涨停池北京时间；日K三节点；估值改数据中心）
- 必改：`ios/App/App.swift`（许可标注、专题失败保留旧值、自动刷新只刷报价、提醒直达、
  自选添加反馈/删除确认、回测选股同步、模拟删除确认/费用口径、消息面来源标注）
- 必改：`ios/App/ExtraViews.swift`（详情/资金情绪/板块/龙虎榜/日历/备份逐页提示与截断修复，
  备份导入校验与导入前数据恢复）
- 必改：`ios/App/Models.swift`（BoardItem 成交额/领涨股、MarketMood 来源与问题标注；
  不动本地持久化模型与备份格式）
- 必改：`ios/App/WatchlistImport.swift`（OCR 方向映射、读图失败提示、可重选同一张图）
- 新增：`ios/Tests/TopicParserTests.swift`（14 个专题解析用例）
- 必改：`ios/project.yml`（1.4.2 build 9）
- 必改：`source.json`（新增 v1.4.2 条目，下载地址指向 v1.4.2 Release）
- 必改：`README-最少步骤.md`（本清单）
- 未改不用传：`.github/workflows/build-ipa.yml`、`ios/App/QuoteValidation.swift`、
  `ios/App/Backtest.swift`、`ios/Tests/QuoteValidationBoundaryTests.swift`、Assets 图标文件

上传顺序：先推 `main` 等 Actions 测试门禁（36 个用例）通过，再打 tag `v1.4.2` 发 Release；
测试没过不要打 tag。覆盖安装前先在旧版导出备份，装好再导出并核对账户/自选；
真机逐页点一遍：首页刷新、自选详情体检/公告、回测、模拟、消息面全部子页、
更多/备份/主题/截图导入，专题页应能出数据或如实标注哪项暂取不到。

## v1.4.1 相对 v1.3.0 上传 GitHub 清单（历史）（完整，照此覆盖上传）
版本号已定：`MARKETING_VERSION 1.4.1`、`CURRENT_PROJECT_VERSION 8`，不要再改。
为防漏传，建议把下面整套文件按原路径覆盖上传到仓库 `x5217613-byte/gu-piao-ios-app`
（同名覆盖、新文件新建）；其中标「新增/必改」的是 v1.3.0 之后变了的，
其余是完整工程的一部分，一并传可保证仓库与本地一致：

- 新增/必改：`.github/workflows/build-ipa.yml`（测试门禁）
- 新增/必改：`ios/App/QuoteValidation.swift`（双源校验与新鲜度分开，新文件）
- 新增/必改：`ios/Tests/QuoteValidationBoundaryTests.swift`（22 个边界用例，新文件）
- 新增/必改：`ios/App/QuoteService.swift`（腾讯+新浪双源、东财第三源诊断）
- 新增/必改：`ios/App/App.swift`（新鲜度展示/触发文案与拦截）
- 新增/必改：`ios/App/Models.swift`（Quote 昨收/成交量/可信/缓存字段）
- 新增/必改：`ios/project.yml`（1.4.1 build 8、GuPiaoTests target 与 scheme 测试动作）
- 新增/必改：`source.json`（含 v1.4.1 / v1.4.0 版本条目，下载地址指向 v1.4.1 Release）
- 新增/必改：`README-最少步骤.md`（本清单）
- 一并覆盖（完整工程）：`ios/App/Backtest.swift`、`ios/App/ExtraViews.swift`、
  `ios/App/WatchlistImport.swift`、`ios/App/Assets.xcassets/Contents.json`、
  `ios/App/Assets.xcassets/AppIcon.appiconset/Contents.json`、
  `ios/App/Assets.xcassets/AppIcon.appiconset/icon-1024.png`
- 不要上传：生成的 `ios/GuPiao.xcodeproj/`、`ios/App/Info.plist`（XcodeGen 生成）、
  `ios/build/`、`ios/build-test/`、`TestResults.xcresult`、`Payload/`、`*.ipa`；
  `回报-*.md` 是本地回报，不影响构建，可不传。

上传顺序：先推 `main`（Actions 会先跑测试门禁、再打包 artifact，不发 Release），
确认测试通过后再打 tag `v1.4.1` 推上去发 Release；测试没过不要打 tag、不要发版。

## v1.4.1 覆盖安装后验收（先备份，再核对 4 户）
1. 覆盖安装前（旧版还能打开时）先在 App「更多 → 备份与恢复」导出一份备份并保存好；
   覆盖安装后第一件事再导出一份新备份，确认能生成、能保存。
2. 逐户核对 4 个模拟账户都在：账户名、现金、本金与升级前一致（#3/#4 同名是旧问题，
   不要因此误删；改名不许重名）。
3. 每户核对持仓（代码/股数/成本）与成交记录（笔数、最近几笔的买卖/股数/价格/费用）没丢、没串户。
4. 核对自选股清单（只数与代码）和提醒、主题颜色还在。
5. 任一项对不上：先别删 App、别清数据，保留新旧两份备份再排查；确认无误前不要做新的模拟成交。

## 推更新（作者/维护者）
1. 改代码，`ios/project.yml` 里 MARKETING_VERSION 升版（如 1.0.1）。
2. `source.json` 里 versions 加新版（version/date/downloadURL 指向新 Release）。
3. 先推 `main` 等 GitHub Actions 测试门禁通过，再打 tag 推上去
   （如 `git tag v1.4.1 && git push origin v1.4.1`）自动发 Release；
   测试失败不会出 IPA、不会发 Release，不要绕过。
4. 用户在 SideStore 里看到更新，点 Update 即可，本地数据保留；
   覆盖安装后先导出备份、核对账户与自选（App 与空间数据不互通，各核各的）。

更新源地址：
`https://raw.githubusercontent.com/x5217613-byte/gu-piao-ios-app/main/source.json`
别人也能用：装 SideStore + 加这个更新源，各自数据独立、各自续签。

## 安全红线
- 只用官方渠道下 iloader/SideStore/WireGuard，不用「免签/企业签」。
- Apple ID 密码、验证码、pairing file 不发聊天、不存文件、不外传。
