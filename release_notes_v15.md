> 🤖 **本项目由 DeepSeek-V4.1-Flash-1214 全程自主完成！** 从逆向解包、源码分析、AI 接管原版 3D 角色、双协议接入、交互修复、单文件打包到 GitHub 部署，全部由 AI 自己破解、自己修改、自己测试、自己部署。

# Buckshot Roulette AI Edition v1.5.0（Windows x64 完整包）

修复与新增汇总：

- **自定义道具与子弹**（原版规则）：起始生命、9 种道具的启用/每人上限/场上上限、4 个弹匣的实弹/空包弹/道具数（-1 随机）。
- **干扰器完整走原版确认流程**：第一/第三人称 AI 都调用原版 `SetValidTargets → GetInput → ConfirmButton`，包含 1.5 秒确认、镜头转向被干扰者再转回、真正施加 Jammer 并跳过目标回合；修复非房主 AI 永远无法干扰的问题。
- **手部动画修复**：撤销会隐藏动态手的 ResetItemHands；道具分发先等原版开盖动画再抓取；第三人称拿枪动画通过显式 AnimationLibrary 播放；干扰器退出动画不再被提前打断，避免手消失、道具枪悬浮或尸体继续按压。
- **内存日志查看窗口**：按回合记录行动、道具、目标、开枪结果、模型输入输出与思考内容、HTTP 状态、回退状态；只存内存，退出自动清空。
- OpenAI `/chat/completions` 与 Anthropic `/v1/messages` 双协议、模型列表拉取、Effort 思考强度滑块、⚡1.5x 开关、慢模型在途锁。

解压到纯英文路径，双击 `Buckshot Roulette AI Edition\Buckshot Roulette AI.exe` 即可运行；保持三个 Steam 模拟文件同目录。

SHA-256：`38a7d7ac7fd2cf9a79579265cd1ac4ecd53c85585945a81d8b9f87870e80cffd`
