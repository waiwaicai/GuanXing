# 同类 iOS 客户端调研（2026-12-24）

本次只阅读公开仓库与 README，不复制第三方代码。

| 项目 | 可借鉴做法 | 观星对应实现 |
| --- | --- | --- |
| [jo32/tvbox-silicon](https://github.com/jo32/tvbox-silicon) | 多订阅合并、刷新失败保留最后可用副本、按订阅组织片源 | 递归导入只追加，失败不删除旧源；保存订阅并支持全部刷新 |
| [Jstrom2022/tvbox-Swift](https://github.com/Jstrom2022/tvbox-Swift) | JSONC 容错、独立核心包、XcodeGen 与 CI | 继续使用 `GuanXingCore` 独立包与现有 CI，并补格式回归测试 |
| [gaojunxiangfree/ming-tv-ios](https://github.com/gaojunxiangfree/ming-tv-ios) | 全源增量搜索、真实链路验证、核心层独立验证 | 保留现有增量搜索，内置源逐项验证片单、播放地址与样本媒体 |
| [lndh4980/tvbox-simple](https://github.com/lndh4980/tvbox-simple) | GitHub Actions 产出未签名 IPA | 沿用现有 macOS 构建与工件上传流程 |

没有引入 VLCKit、JavaScript / JVM Spider 运行时或第三方播放器依赖，避免扩大包体和授权边界。动态脚本源仍按协议能力明确支持或跳过。
