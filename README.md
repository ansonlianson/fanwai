<p align="center">
  <img src=".github/assets/banner.jpg" alt="番外：每首歌都有故事" width="100%">
</p>

<p align="center">
  <a href="https://testflight.apple.com/join/TBykrw6v"><img src="https://img.shields.io/badge/TestFlight-%E5%8A%A0%E5%85%A5%E6%B5%8B%E8%AF%95-dbcca6?style=flat-square&labelColor=231c14&logo=apple&logoColor=edebe3" alt="TestFlight"></a>
  <img src="https://img.shields.io/badge/iOS-27%2B-dbcca6?style=flat-square&labelColor=231c14&logo=apple&logoColor=edebe3" alt="iOS 27+">
  <img src="https://img.shields.io/badge/Swift-6-dbcca6?style=flat-square&labelColor=231c14&logo=swift&logoColor=edebe3" alt="Swift 6">
  <a href="CHANGELOG.md"><img src="https://img.shields.io/badge/%E7%89%88%E6%9C%AC-0.5.42%20%2862%29-dbcca6?style=flat-square&labelColor=231c14" alt="0.5.42 (62)"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF-%E4%BF%9D%E7%95%99%E6%89%80%E6%9C%89%E6%9D%83%E5%88%A9-8c8578?style=flat-square&labelColor=231c14" alt="许可 保留所有权利"></a>
</p>

<p align="center">
  <b>简体中文</b> · <a href="README.en.md">English</a> · <a href="https://fanwai.xyz">主页</a> · <a href="CHANGELOG.md">更新记录</a> · <a href="https://fanwai.xyz/privacy">隐私说明</a>
</p>

番外是一个 iPhone App。在 Apple Music 放一首歌，它去找这首歌的来历，还有和它有关的电影、动画、游戏、原曲和翻唱。每段故事都带着出处，点开就能看原文。

## 安装

<a href="https://testflight.apple.com/join/TBykrw6v"><img src="https://img.shields.io/badge/%E5%9C%A8%20TestFlight%20%E5%AE%89%E8%A3%85-dbcca6?style=for-the-badge&labelColor=231c14&logo=apple&logoColor=17130e" alt="在 TestFlight 安装" height="36"></a>

1. 在 iPhone 上安装 Apple 的 [TestFlight](https://apps.apple.com/app/testflight/id899247664)。
2. 用 iPhone 打开 <https://testflight.apple.com/join/TBykrw6v>，点「接受」，再点「安装」。

需要 iPhone 和 iOS 27。公开测试当前为 0.5.40（60）；本仓库 App 源码为 0.5.42 (62)，已进入内部测试。

## 0.5.42 有什么新变化

- 无需体验码，首次打开选好音乐平台即可进入。
- 长按故事原文生成分享图，也可以分享作品卡片、关系图和已有的多跳关联。
- 用操作按钮、主屏小组件或锁屏控制「查这首歌」，查好后回 App 看同一个任务。
- 收藏支持多选，此刻页菜单里可以打开设置、反馈和联系作者。

## 一首歌能翻出什么

- **原曲和翻唱**：这首歌改编自哪一首，又被谁翻唱、采样过。
- **出自哪部作品**：它是哪部电影、动画或游戏里的歌；如果是改编版，原声带里对应哪一首。
- **同一部作品的其他歌**：片头曲旁边，放着同一部的片尾曲和插曲。
- **幕后**：谁写的，为什么写，录的时候发生了什么。只收找得到出处的；找不到就空着，不编。

## 开始用

1. **安装番外**，见上面的「安装」。
2. **选你听歌用的 App。** Apple Music 会自动跟着正在播放的歌。QQ 音乐和网易云音乐：在歌曲页点「分享」，复制链接，回到番外粘贴。
3. **放一首歌。** 卡片先出来，故事要多等一会儿。0.5.42 可以直接查找，也可以在设置里填自己的模型密钥。公开测试版 0.5.40 仍使用原有体验码或自带密钥流程。

## 它是怎么做的

番外先查 Wikidata、MusicBrainz、维基百科这些公开资料库，能确定的关系直接用；剩下的交给你接的大模型联网搜索（DeepSeek 的搜索工具，或 OpenAI Responses 接口自带的网页搜索）。模型写出的关系和故事，番外会拿它引用的原文核对，对不上的不显示。封面和海报来自 iTunes 公开目录、豆瓣和 Wikimedia。

番外没有账号系统或广告。收藏和浏览记录默认保存在手机上。用自己的模型密钥时，查找请求直接发给所选服务商。使用番外提供的查找服务时，请求经过中转（`Server/relay`），保留查找歌曲、用量和费用记录。主动提交反馈才会附上当时的歌曲、故事、关联和有限诊断信息。开启收藏用量记录时，收藏和移出可发送对应结果快照，可在 App 内关闭。需要删除记录或了解 90 天保留范围，可查看 [隐私说明](https://fanwai.xyz/privacy)。

## 从源码编译

需要 macOS、Xcode（带 iOS 27 SDK）和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。

```sh
brew install xcodegen
xcodegen generate     # 生成 Pianwai.xcodeproj
Tools/test.sh         # 编译，并在 iPhone 模拟器上跑单元测试
```

公开源码不带模型密钥。装到真机时，需要在 Xcode 配置你自己的开发团队、App 与小组件包名，以及两个 target 共用的 App Group。

公开仓库里，内置示例用到的专辑封面、电影海报和人物照片换成了灰色占位图，版权归各自权利人；App 安装包里是原图。读取内部评测材料、或者用到网站文章存档的测试不在公开仓库里。

## 仓库结构

```
Sources/          App（SwiftUI，iOS 27）
  Discovery/      查找：公开资料库、模型联网搜索、核对出处
  Catalog/        Apple Music 和 iTunes 曲库、作品身份
  Archive/        本机保存的作品、关系和故事
  Playback/       正在播放、QQ 音乐和网易云音乐、插播
  Shop/           唱片店界面：此刻、唱片箱、灯光
  Map/            关系图
  Onboarding/     首次打开的引导和查找服务授权
  Settings/       模型服务、写法、用量
  Feedback/       当前结果快照、待发送队列与反馈提交
  Sharing/        故事及关联分享图
  Support/        图片、字体等公共部分
LookupWidgets/    主屏小组件与锁屏控制
SharedLookup/     查找进度与系统入口共享代码
Resources/        界面图片和内置数据
Tests/  UITests/  单元测试、界面测试
Server/
  relay/          查找中转、管理后台与结果反馈（Go，只用标准库）
  site/           fanwai.xyz 的网页
  deploy/         Caddy、systemd 和部署脚本
Design/prompts/   查找和写故事用的提示词
project.yml       XcodeGen 工程配置
```

## 版本

每个公开版本是一份经过分发处理的源码快照，标签写作 `v<版本>-<构建号>`。当前 App 源码版本 0.5.42 (62)，对应同号 TestFlight 构建；服务器源码对应已部署的免码查找与反馈服务。来源及公开处理见 [源码说明](SOURCE.md)，改了什么见 [更新记录](CHANGELOG.md)。开发过程中的记录不在这里。

## 反馈

- **0.5.39 起**：此刻页右上「更多」→「反馈」→「提交反馈」，可直接反馈当时的故事与关联；不会重新查歌或扣体验次数。
- 显示「已收到」表示已送达；「已保存，稍后发送」表示先留在手机，联网或回到 App 后补发。
- 旧版本可在 TestFlight 里用「发送 Beta 版反馈」，截屏后也会弹出。
- 其他联系方式见 [fanwai.xyz](https://fanwai.xyz/support)。
- 安全问题请在本仓库的 [Security › Report a vulnerability](https://github.com/ansonlianson/fanwai/security/advisories/new) 私下提交，不要公开发布。

这个仓库不收 Issue 和 Pull Request。

## 许可

源码公开，只供阅读。**这不是开源项目**：著作权归作者所有，未经书面许可不得复制、修改、分发，也不得用来编译、发布任何应用或服务。详见 [LICENSE](LICENSE)。

---

<sub>© 2026 anson · Apple Music、QQ 音乐、网易云音乐、DeepSeek 等名称和图标归各自权利人所有。</sub>
