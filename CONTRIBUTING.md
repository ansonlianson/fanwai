# 一起改番外 · Contributing

谢谢你愿意帮忙。番外是一个人维护的小项目，下面是让改动顺利合进去的几件事。

## 怎么开始

1. 按 README 的「从源码编译」跑起来。模拟器里有内置的示例歌曲，调界面、调动画不需要任何密钥，也不花钱。
2. 要查真实的歌，在「设置」→「查歌服务」填你自己的 DeepSeek 或 OpenAI 密钥。番外的免费查歌服务只给官方 TestFlight 版，自己编译的版本连不上。
3. 改之前先开个 Issue 说说打算，尤其是改界面、改交互或加功能的。小的 bug 修复可以直接提 Pull Request。

## Pull Request

- 一个 PR 只做一件事，说明改了什么、为什么改；界面改动附上前后截图或录屏。
- 跑一遍 `Tools/test.sh`。仓库里有几项已知会失败的测试，PR 里不要新增失败。
- 界面文字用中文全角标点，引号用「」。不加解释机制的说明文字。
- 不要提交密钥、Token、私人邮箱或别人的作品图片。

## 合并之后

公开仓库是每个版本的源码快照。你的 PR 合并后，会被带进开发主线，在下一个 TestFlight 版本里发布，下一份快照也会包含它。

## 许可

提交到本仓库的内容按 Apache License 2.0 授权（见 LICENSE 第 5 条），和仓库里其他代码一样。

---

Thanks for helping. Build it with `Tools/test.sh` (the simulator runs on bundled sample songs, no key needed), open an issue before larger changes, keep one change per pull request with before/after screenshots for UI work, and never commit keys or tokens. Merged pull requests ship in the next TestFlight build and the next public snapshot. Contributions are licensed under the Apache License 2.0 (section 5).
