# LookUpCards

LookUpCards 是一款 macOS 卡片与权益管理工具。你可以把信用卡、储蓄卡、年费、活动细则和消费进度放在一处，日常用 Apple 提醒事项接收简短提示。

## 功能

- **卡片和银行**　手动添加、编辑或从 1Password 导入卡片。预置常见银行及卡组织标识，选用银行即可显示 Logo。也可以自定义银行、Logo、官网、备注和卡面。
- **权益与提醒**　编辑年费、活动细则、续期状态、日期和循环规则。关联 Apple 提醒事项后可同步完成状态。权益说明可写入「银行」备忘录，并凭匹配码更新原笔记。
- **达标进度**　设置月度、年度或指定活动期的金额、笔数和积分目标，选择适用卡片与渠道。金额和笔数可根据已刷流水累计，也可以手填截至某日的累计值。
- **大额流水**　记录金额、卡片、渠道、收款对象、日期和已刷／待刷。支持简单算式、自定义筛选和重复截图检查。
- **手机记账**　从同一局域网扫码，选取或粘贴付款截图，经 Mac 本地识别和复核后入账。也可生成限时的只读消费进度快照。

## 构建

需要 macOS 14 或更新版本。构建需要完整 Xcode 26 或更新版本，Liquid Glass 界面会在支持它的 macOS 上启用。

```sh
git clone https://github.com/LookUplus/LookUpCards.git
cd LookUpCards
./build.sh
open 'outputs/LookUp Cards.app'
```

构建脚本默认使用 `/Applications/Xcode.app`。如果 Xcode 安装在其他位置，请将 `LOOKUP_CARDS_DEVELOPER_DIR` 指向该 Xcode 的 `Contents/Developer` 目录。构建产物采用本机临时签名，适合从源码在本机运行。

## 第一次使用

1. 从空白档案开始。在「新建」里添加银行和卡片，或登录 1Password 桌面应用、安装 `op` CLI 并开启 CLI 集成后导入。
2. 为卡片添加权益、活动期限和提醒。需要双向同步时，在 Apple 提醒事项中准备 `Credit Card` 列表，并从 App 主动导入或同步一条权益。
3. 在「月度消费」添加达标目标或大额流水。内置银行活动是参考模板，报名及计分以各银行实际规则为准。

## 搭配 AI Agent 整理资料

卡片多、权益细则和循环提醒比较繁琐时，可以让 Codex 等 AI App 的 Agent 先整理，LookUp Cards 负责预览和保存。适合从你提供的银行条款、公开活动页和现有卡片资料批量建立待办。

1. 打开「导入 → 批量编辑资料」，点「复制示例」作为输出格式。已有记录可以点「复制现有资料」，交给 Agent 时保留对应的 `id`，它可用于定位需要编辑的记录。
2. 把要整理的规则和格式交给 Agent。可以这样说：

   > 按 LookUp Cards 的示例，把我提供的资料整理成一个 `version` 为 `1` 的 JSON。新增时保留卡名、发卡行和卡组织。修改已有卡片或权益时沿用其 `id`。有期限、渠道或门槛的说明写进 `details`。我确认过的提醒才填写日期和循环规则。

3. 粘贴得到的 JSON，或打开 Agent 生成的 UTF‑8 JSON 文件。检查「预览变更」中的新增和更新，再点保存。

批量保存写入本机档案。需要创建或改动 Apple 提醒事项时，在权益编辑器里按需同步。复制的现有资料包含银行备注、卡名、年费和待办细则，完整卡号、尾号、有效期、额度、消费流水和钥匙串信息留在本机。

### JSON 支持的字段

- `banks` 按名称匹配银行，可以填写 `name`、`website` 和 `notes`。
- `cards` 接受 `id`、`name`、`bank`、`network`、`type` 和 `annualFee`。`type` 为 `credit` 或 `debit`。
- `benefits` 接受 `id`、`title`、`bank`、`cardID`、`cardName`、`category`、`details`、`schedule` 和 `renewal`。同批新增的卡片可用 `cardName` 关联，已有卡片优先使用 `cardID`。
- `schedule.date` 用带时区的 ISO 8601 日期时间。全天提醒可指定 `hasTime: false`。`repeatRules` 支持 `daily`、`weekly`、`monthly` 和 `yearly`，星期字段 `weekdays` 从星期日的 `1` 到星期六的 `7`，`monthDays` 可设指定日或以 `-1` 表示月末。完整的当前规则可通过「复制现有资料」取得。
- 更新时，省略字段即可保留原值，空字符串可清空可选文字。需要取消日期和循环时，可使用空的 `schedule` 对象。多张同名卡或多条同名权益使用对应的 `id` 消除歧义。

## 为卡片选择卡面

在卡片编辑器点击「选择卡面」。可以复用已有卡面，也可从本机文件或剪贴板导入图片。裁剪框锁定银行卡 ID‑1 的长短边比例，可切换横向或纵向、拖动位置并缩放。点击「应用裁剪」后再保存卡片。

「Cardentify」页面可打开官网。选好单张卡面后，将复制的图片粘贴到 App，或导入下载的图片。保存后可离线显示，并保留来源入口。目录由 Cardentify 官网提供浏览。 [Cardentify](https://cards.no2.ac/)

## 数据保存

卡片档案、权益、图片和流水存于 `~/Library/Application Support/LookUpCards/`。完整卡号存于 macOS 钥匙串。卡面图可通过卡片编辑器从本机选择，银行 Logo 可通过银行资料添加。启用 Apple 提醒事项或备忘录联动时，对应内容由相应系统应用管理。

## 项目结构

- `Sources/`　SwiftUI 界面、账本、导入和同步逻辑
- `Resources/`　App 元数据、银行与卡组织标识、卡面目录
- `Tools/`　App 图标生成工具
- `build.sh`　本机构建入口
