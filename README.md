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

## 数据保存

卡片档案、权益、图片和流水存于 `~/Library/Application Support/LookUpCards/`。完整卡号存于 macOS 钥匙串。卡面图可通过卡片编辑器从本机选择，银行 Logo 可通过银行资料添加。启用 Apple 提醒事项或备忘录联动时，对应内容由相应系统应用管理。

## 项目结构

- `Sources/`　SwiftUI 界面、账本、导入和同步逻辑
- `Resources/`　App 元数据、银行与卡组织标识、卡面目录
- `Tools/`　App 图标生成工具
- `build.sh`　本机构建入口
