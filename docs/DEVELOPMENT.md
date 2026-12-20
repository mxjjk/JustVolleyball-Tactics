# VolleyTactics · 开发与测试

[返回项目首页](../README.md)　·　[玩家手册](PLAY.md)

## 开发安装与打包

仓库根目录的 [Install.cmd](../Install.cmd) 和 [Restore.cmd](../Restore.cmd) 会提示粘贴游戏目录，也可提前设置环境变量 JV_GAME_DIR。开发测试脚本接受 -Game 参数。直接安装也可调用 `tools/install.ps1 -Game "游戏目录"`，卸载再加 `-Restore`。安装前备份到安装器所在目录的 `local/backups`。只管理游戏下的 FixedSetter 自有文件和 override.cfg 中的 JVFixedSetter 项。游戏更新后若游戏包哈希不同，模组会停用，仍可卸载。回退可使用对应旧版本安装器，卸载不等于回退。

用 PowerShell 7 从仓库根目录运行。首次运行测试时，粘贴 Steam 的「浏览本地文件」打开的目录。第二条命令会自行重新打包，发版时直接运行第二条即可。没有简体汉化就去掉 `-WithChinese`。

```powershell
pwsh -NoProfile -File .\tools\package.ps1
pwsh -NoProfile -File .\tests\package.ps1 -WithChinese
```

版本取自 `src/bootstrap.gd` 的 `VERSION`。构建使用当前工作区，只收录指定源码、安装及诊断脚本、三个按钮、MIT 许可证和玩家说明。新增运行脚本时同步更新打包、安装、测试及旧版迁移逻辑。只分发验证通过的 `dist/VolleyTactics-v<版本>-Windows.zip`。历史源码 ZIP 和整个仓库目录均不作为玩家包。

打包测试解压 ZIP 并调用实际 CMD。在 `local/package-*` 的隔离副本检查安装、重装、卸载、配置保护、菜单和 6v6，另一次启动故意触发测试错误，检查诊断包。测试结束移除复制的游戏与汉化文件，保留本地报告。`injected.log` 中的测试错误是预期结果。

## 开发与验证

- [bootstrap.gd](../src/bootstrap.gd) 处理离线检查、安装与还原 AI、快捷键和标记。[selector.gd](../src/selector.gd) 提供中文入口。
- [team.gd](../src/team.gd) 管理两队各自的职责和轮转，协调同一次一传后的接球人选。[brain.gd](../src/brain.gd) 对接原版 TeamBot。
- [attributes.gd](../src/attributes.gd) 定义属性、处理单个球员和触球。用 `pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -Attributes` 做对照。
- 在项目根目录用 PowerShell 7 执行下列命令。测试使用 `lab` 隔离副本和用户目录，需要原版游戏已安装并关闭。无汉化时去掉 `-WithChinese`。

```powershell
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -MenuLaunch
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -DefaultLaunch
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -PlayerRole S -Rotation 3
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -PlayerRole MB1 -Rotation 0
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -PlayerRole OH1 -Rotation 0 -CallForSet
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -BackLane 3 -CallForSet
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -BackLane 2 -Mirror
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -QuickSet
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase wing
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase freewing
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase bailout
pwsh -NoProfile -File .\tools\test.ps1 -Frames 660
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase front
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase back
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase save
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase switch -Rotation 5
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase late
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase opnear
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase opassist -Rotation 1
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase opfar
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase left -Rotation 4
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase switch -FixedFps 60 -Frames 1400 -TestSeed 150
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase block
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase repeat
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase rebound
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase dig
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase tip35
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -ReplayCase tip36
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -DecisionBench
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -Scrimmage -TestSeed 150
pwsh -NoProfile -File .\tools\test.ps1 -WithChinese -Scrimmage -SingleSet -TestSeed 189
```

[选位测试](../tests/roles.gd) 用 `-PlayerRole OH1`、`MB1`、`OP` 或 `S` 指定键盘玩家的职责，`-Rotation` 指定投放一传时本方的轮次。检查六次轮转、对角、标记、手动控制权、选人和让球。用 `-MenuLaunch` 检查从首页进入标准本地比赛、标题栏位置、选位、取消、确认、人数变化和返回后重新打开。

加 `-CallForSet` 检查 X 的输入、提示、边线外助跑、连续要球、时效、关闭战术和真实传球轨迹。单独用 `-ReturnMenu` 从 6v6 返回主菜单一次，再直接切换场景一次，检查 AI、标记、菜单按钮和再次开局。单独用 `-QuickSet` 给电脑二传一记可组织的高球，检查副攻能否在第 88 个物理帧之前完成第三拍扣球。`-DecisionBench` 还检查两边各六种轮转下的职业参数、发球选点、空网中路和边路选择。

在常规自动分配测试里，可加 `-Rotation 0` 到 `-Rotation 5` 指定全电脑一方的起始轮次，默认序号 3。这一组在首发过网后送一记深球给主攻，检查后排 S 能否提前插上。全场模拟保留随机发球。加 `-Installed` 会校验并加载游戏目录中的五个模组脚本，仍由独立的测试进程运行。`front`、`back` 和 `save` 检查让位、插上和救球。`switch` 检查主攻从 2 号位到 4 号位完成扣球、己方保护及对手三名后排的实际位置。`late` 检查低短球改走中路。`opnear` 与 `opfar` 检查 S 一传后接应能否正确接手或让球。`opassist` 让接应带着二次进攻的倾向接一记高球，检查他是否仍把球传给队友完成第三拍。这项检查对出手动作要求严格。原版 AI 有时会改用垫球，日志里会单独记录触球人和动作类型。`left` 切到另一边的电脑队，检查左偏一传后的右侧进攻与对面真人守 5 号位时的补位。可用 `-TestSeed` 设定测试随机种子，`-FixedFps` 设定无窗口逻辑测试的运行帧率。调高后需相应增加 `-Frames`。

[防守专项测试](../tests/defense.gd) 只在隔离副本中运行。`block` 检查真人向中路移动时，副攻能否在扣球附近举手拦网。`repeat` 另给副攻保留上一次已起跳的状态。`rebound` 检查球向对面反弹时两翼能否保持间距。`dig` 检查直接打到左后场时 5 号位能否接起。

`-DecisionBench` 另做 84 次网前间距检查，并在双方共十二种轮次和视角下调用实际战术代码，每种检查一千次。它统计战术判断和断言的时间，不模拟整场比赛。`-Scrimmage` 运行完整的离线对局，默认 7 分制、三局两胜，双方都是电脑。加 `-SingleSet` 可跑一局 10 分制的比赛。测试场景会临时释放本机的键盘席位，确认十二人都有 AI 在思考，并记录轮换、触球、拦网、反弹时两翼的间距及换边后的比分。安装到游戏中的模组不会接管真人。两项测试都会另报含启动和退出在内的总耗时，详细结果在 `lab/report.txt`，下次运行会覆盖。

### 对比双方难度

在 PowerShell 7 里运行。0 到 3 依次为跟随游戏、进阶、精英、大师，`-Base` 指游戏自身的难度。每个组合都会交换两队再跑一次。默认跑两组种子、六种组合，共 24 局。每个并行进程临时复制约 280 MiB 的游戏文件，退出后只留本地报告和测试脚本。

```powershell
& .\tools\compare.ps1 -Seeds 137,189 -Base 2 -Jobs 4
$run = (Get-ChildItem .\local\compare-* -Directory | Sort-Object Name | Select-Object -Last 1).FullName
& .\tools\summarize.ps1 -Run $run | Format-Table
& .\tools\summarize.ps1 -Run $run -ByOpponent | Format-Table
& .\tools\compare.ps1 -Pairs '03' -Seeds 150 -Base 1 -Match
```

每个测试目录的 `results.jsonl` 保留比分和事件计数。汇总中的胜负按局统计。判断频率按活球期间每名电脑每秒有判断的物理帧数计算。防守触球比例按对方第三拍扣球后下一次可归属的触球是否为本方计算，无法区分有效防守与失控触球。测试不会录制真人回放。

参见 [难度对照和快攻验证](DIFFICULTY.md) 与 [历史验证笔记](research.md)。使用 `git log --oneline --decorate` 查看里程碑。测试副本、私人回放、游戏资源和备份均不提交。
