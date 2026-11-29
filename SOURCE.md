# 源码说明

GitHub 预发布源码为 **0.5.42（62）**，对应 2026 年 11 月 29 日进入内部测试的构建。公开 TestFlight 当前提供 **0.5.40（60）**。

- App、查歌小组件与服务源自冻结提交 `553a86b30194179017a50786955e7c19a3438404`。下方中转文件与冻结版本逐字节一致。
- 分发时去掉内部构建步骤、私有评测与第三方网页存档。示例用的第三方封面、海报和人物照片换成占位图。
- 从公开源码构建的 App 在「联系作者」打开官网支持页。公开网页副本也使用支持页或 TestFlight 反馈。

## 中转源码 SHA-256

```text
7897bf426c238152498d5bc1c7fe02e3450127812dc320f7ed38438a8c2ad95e  Server/relay/cli.go
ee445e227799c88b197500500b25f953b8b0136d277222c85706b983c1f93fa4  Server/relay/feedback.go
6e10bca87b7a86933ab9afd0ab7599dd651f4e35b6813494ed6423e6c09f3b7a  Server/relay/feedback_test.go
9eb1a5802978f992a52ec5d97849ce1fccdb1a3f71f0de3b3f39ad9a661de77c  Server/relay/go.mod
ad88e8f948a581caa2be0b21ff75cf89f39324e29db374203ec62cdabcfbb78c  Server/relay/main.go
60546085c70fd375ef350a3056eed49ec8b06ff23f3eace6f95085a47a66e344  Server/relay/main_test.go
21ed1f8cfc73799e13c038efda7979907a8428f0749c294f5ecfce805d8d4c1b  Server/relay/management.go
a794c74f0a485f7f0d9b65f6f13169d90596b12c6c2b6514d62a4a960e0b7be7  Server/relay/management.html
6f03d3948a4c2f10bc4e035c4775922ed0b7492b6ce4705a6965ea0b54e53e6c  Server/relay/management_test.go
722d3974b0b6538d79d388a8eb49af01e5004082f09709ef261c6999f5d72be9  Server/relay/open_access.go
99245ee9faaefdd8a2b1652eff59871461504af323c015c0aa0983c02545ba6c  Server/relay/open_access_test.go
bcc0d8c91b3b46855dc322eff7feaecd862757a094247f04028e143cf0222a2c  Server/relay/star_feedback.go
b498fad1c6e5a67eddfe48d177cfd0707614388e08021d0fa9b86293679cb9b3  Server/relay/star_feedback_test.go
```

源码只供阅读，使用条件见 [LICENSE](LICENSE)。
