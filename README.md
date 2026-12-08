<p align="center">
  <img src=".github/assets/banner.jpg" alt="番外：每首歌，都有番外。" width="100%">
</p>

<p align="center">
  <a href="https://fanwai.xyz/#waitlist"><img src="https://img.shields.io/badge/TestFlight-%E7%94%B3%E8%AF%B7%E6%B5%8B%E8%AF%95-dbcca6?style=flat-square&labelColor=231c14&logo=apple&logoColor=edebe3" alt="TestFlight"></a>
  <img src="https://img.shields.io/badge/iOS-27%2B-dbcca6?style=flat-square&labelColor=231c14&logo=apple&logoColor=edebe3" alt="iOS 27+">
  <img src="https://img.shields.io/badge/Swift-6-dbcca6?style=flat-square&labelColor=231c14&logo=swift&logoColor=edebe3" alt="Swift 6">
  <a href="CHANGELOG.md"><img src="https://img.shields.io/badge/%E7%89%88%E6%9C%AC-0.5.68%20%2889%29-dbcca6?style=flat-square&labelColor=231c14" alt="0.5.68 (89)"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF-Apache--2.0-dbcca6?style=flat-square&labelColor=231c14" alt="许可 Apache-2.0"></a>
</p>

<p align="center">
  <b>简体中文</b> · <a href="README.en.md">English</a> · <a href="https://fanwai.xyz">主页</a> · <a href="CHANGELOG.md">更新记录</a> · <a href="https://fanwai.xyz/privacy">隐私说明</a>
</p>

番外是一个 iPhone App。放一首歌，它去找这首歌的来历，还有和它有关的电影、动画、游戏、原曲和翻唱。每段故事都带着出处，点开就能看原文。支持 Apple Music、QQ 音乐和网易云音乐。

<p align="center">
  <img src=".github/assets/screens.jpg" alt="此刻、唱片墙、线索和查歌服务四个页面" width="100%">
</p>

<p align="center"><sub>从左到右：此刻、唱片墙、线索、查歌服务。</sub></p>

## 安装

番外现在用 TestFlight 内测。到 [fanwai.xyz 申请测试](https://fanwai.xyz/#waitlist)，留下称呼和邮箱，通过后 TestFlight 邀请会发到这个邮箱。

需要 iPhone 和 iOS 27。也可以[从源码编译](#从源码编译)，用自己的 DeepSeek 或 OpenAI 密钥。

## 0.5.68 有什么新变化

- **可以用自己的密钥查歌。** 在「设置」→「查歌服务」选 DeepSeek、OpenAI，或其他支持 OpenAI Responses 接口的服务，粘贴密钥后自动检查能不能用。
- **设置重新排了**，分成查歌、播放、隐私、关于四组。
- **番外的免费查歌只给官方 TestFlight 版。** 服务器用 Apple 的 App Attest 确认请求来自官方安装，自己编译的版本请用自己的密钥。
- **源码改用 Apache-2.0 许可**，欢迎一起改。

## 一首歌能翻出什么

- **原曲和翻唱**：这首歌改编自哪一首，又被谁翻唱、采样过。
- **出自哪部作品**：它是哪部电影、动画或游戏里的歌；如果是改编版，原声带里对应哪一首。
- **同一部作品的其他歌**：片头曲旁边，放着同一部的片尾曲和插曲。
- **幕后**：谁写的，为什么写，录的时候发生了什么。只收找得到出处的；找不到就空着，不编。

## 开始用

1. **安装番外**，见上面的「安装」。
2. **选你听歌用的 App。** Apple Music 会自动跟着正在播放的歌。QQ 音乐和网易云音乐：在歌曲页点「分享」，复制链接，回到番外粘贴。
3. **放一首歌。** 不用注册，也不用自己配模型。卡片先出来，故事要多等一会儿。

每台设备每天有一份免费额度。想多查，或想换 GPT 来查，在「设置」→「查歌服务」填自己的密钥。

## 它是怎么做的

番外先查 Wikidata、MusicBrainz、维基百科这些公开资料库，能确定的关系直接用；剩下的交给大模型联网查。查法有两种：

| 查歌服务 | 怎么查 |
| --- | --- |
| 番外（官方 TestFlight 版的默认） | 请求经过番外的中转（`Server/relay`），由它用作者的 DeepSeek 账户查，费用作者出。 |
| DeepSeek（自己的密钥） | 番外先让模型写搜索词，用 DeepSeek 的搜索接口找网页、读原文，再让模型照着原文写。 |
| OpenAI 或其他服务（自己的密钥） | 用 Responses 接口自带的网页搜索，模型自己搜、自己写，番外记下它看过的网址。 |

模型写出的关系和故事，番外会拿它引用的原文核对，对不上的不显示。封面和海报来自 iTunes 公开目录、豆瓣和 Wikimedia。

番外没有账号系统，不放广告。收藏和浏览记录只在手机上。用自己的密钥时，密钥存在手机的钥匙串里，查歌请求从手机直接发给你选的服务商，不经过番外的服务器。细节见[隐私说明](https://fanwai.xyz/privacy)。

## 从源码编译

需要 macOS、Xcode（带 iOS 27 SDK）和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。

```sh
brew install xcodegen
xcodegen generate     # 生成 Pianwai.xcodeproj
Tools/test.sh         # 编译，并在 iPhone 模拟器上跑单元测试
```

在模拟器里打开就能看到内置的示例歌曲，不需要任何密钥。要查真实的歌，在「设置」→「查歌服务」填你自己的 DeepSeek 或 OpenAI 密钥。

番外的免费查歌服务只认官方 TestFlight 安装：服务器会用 Apple 的 App Attest 核对请求是不是来自作者签名的番外，自己编译的版本连不上它。装到真机时，在 Xcode 里换成你自己的开发团队、App 和小组件的包名，以及两个 target 共用的 App Group。

公开仓库里，内置示例用到的专辑封面、电影海报和人物照片换成了灰色占位图，版权归各自权利人；App 安装包里是原图。读取内部评测材料、或者用到网站文章存档的测试不在公开仓库里。

## 一起改

欢迎提 Issue 和 Pull Request：修 bug、改界面、调动画、加功能、聊想法都可以。动手前可以先开个 Issue 说说打算，大的改动先对一下方向。具体做法见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 仓库结构

```
Sources/          App（SwiftUI，iOS 27）
  Discovery/      查找：公开资料库、模型联网搜索、核对出处
  Catalog/        Apple Music 和 iTunes 曲库、作品身份
  Archive/        本机保存的作品、关系和故事
  Playback/       正在播放、QQ 音乐和网易云音乐、插播
  Shop/           唱片店界面：此刻、唱片墙、唱片箱、灯光
  Map/            线索
  Onboarding/     首次打开、官方查歌服务的登记（App Attest）
  Settings/       设置、查歌服务、模型连接
  Feedback/       结果反馈与待发送队列
  Sharing/        故事及关联分享图
  SystemLookup/   操作按钮、锁屏和快捷指令的「查这首歌」
  Support/        图片、字体等公共部分
LookupWidgets/    主屏小组件与锁屏控制
SharedLookup/     查找进度与系统入口共享代码
Resources/        界面图片和内置数据
Tests/  UITests/  单元测试、界面测试
Server/
  relay/          官方查歌中转、App Attest 校验、管理后台、反馈和测试申请（Go，只用标准库）
  site/           fanwai.xyz 的网页
  deploy/         Caddy、systemd 和部署脚本
Design/prompts/   查找和写故事用的提示词
project.yml       XcodeGen 工程配置
```

## 版本

每个公开版本是一份源码快照，和同号的 TestFlight 构建是同一份代码，标签写作 `v<版本>-<构建号>`。当前版本 0.5.68 (89)，改了什么见[更新记录](CHANGELOG.md)。

## 反馈

- 用番外时遇到的问题、想要的功能，在本仓库开 [Issue](https://github.com/ansonlianson/fanwai/issues)。
- TestFlight 测试者也可以在番外里点此刻页右上「更多」→「反馈结果」，或在 TestFlight 里「发送 Beta 版反馈」。
- 安全问题请在本仓库的 [Security › Report a vulnerability](https://github.com/ansonlianson/fanwai/security/advisories/new) 私下提交，不要公开发布。

## 许可

源代码按 [Apache License 2.0](LICENSE) 授权：可以使用、修改、再发布，也可以商用。「番外」名字和 App 图标不在许可范围内，基于这份代码发布自己的 App 时，请换一个名字和图标。详见 [NOTICE](NOTICE)。

---

<sub>© 2026 anson · Apple Music、QQ 音乐、网易云音乐、DeepSeek、OpenAI 等名称和图标归各自权利人所有。</sub>
