# SmartLock 云端开发记录 · 2026-12-28

## 01:45–01:47 北京时间 · CI 输入与归档

新工作区 fetch 后确认 main 为 42d637d，前一开发分支为 82d47a12b492473852db305aee19597cb08dd21a（领先 8、落后 0）。从后者创建独立分支 codex/smartlock-nightly-20261228。保留 v1.1.1 Build 189，未看到本地 Build 190。仅隔离教学仿真，不上传用户固件或日志。实际模型细分版本、推理档位和服务 tier 不可读，均未知。

Debian 13 x86_64、Git 2.56.1、Python 3.12.14、Node 24.22.3。工作树外安装 Swift 6.2.3（Clang 17）、xPack Arm GCC 15.2.1、Renode 1.17.1 portable（.NET 10.0.15）。Renode 首次查询版本因默认配置目录只读退出 134，改用工作树外可写 HOME、XDG_CONFIG_HOME、XDG_CACHE_HOME 后退出 0。FreeRTOS-Kernel V11.1.0 固定 dbf70559b27d39c1fdb68dfb9a32140b6a6777a0。

- 临时克隆执行原 freertos-check 隔离复制，检查上级 docs/smartlock/NV400F-start.csv 退出 1。现按 Swift 测试相对位置复制该文件，并将其纳入路径过滤。工作流复制片段与 cmp 退出 0。
- 在副本移走 Source/Package.resolved 模拟 Mac 构建后缺失，原 tar 退出 2。改为 git archive HEAD -- Source，解压包再与 HEAD 锁文件比较。执行两份工作流 YAML 解析、各运行块 bash -n、新归档及 cmp 片段，再逐字节核对 759 个文件，合并退出 0。没有运行 GitHub macOS 作业、签名或发布。
- 仓库根目录执行 `python3 -B -m unittest discover -s Source/Tests/Headless -v`，52 项退出 0，含 Arm 探针重建。执行 `node Source/Tests/Headless/smartlock-startup.test.js`，192 项退出 0。Swift 测试另记。
