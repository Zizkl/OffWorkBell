# 下班铃

个人 iOS 下班打卡提醒工具。工程：`OffWorkBell.xcodeproj`；目标 iOS 16.0 或更高。SwiftUI + UserNotifications + UserDefaults，无服务器、账户或网络依赖。

## 使用
首次打开后在首页点“开启通知”并允许通知。默认周一至周五 18:45 开始，每 20 分钟提醒，最晚 23:00。可在提醒设置中修改时间、间隔、工作日和总开关。首页和通知操作均可手动确认或延后 20 分钟；确认只记录用户的手动状态，不代表考勤系统实际结果。撤销今日确认会重新安排当天剩余提醒。历史只列出已确认的日期和时间。

## 排程边界
使用一次性本地通知滚动预安排，最多保留 60 条。启动、回到前台或交互时补充。因 iOS 待发通知数量有限，长时间不打开 App 可能耗尽队列；请定期打开补充。通知关闭、专注模式或系统策略也可能影响展示。延后从点击时刻起算，后续按设置间隔继续，但不超过当天最晚时间；次日恢复正常计划。修改时区或日期后，应打开 App 刷新安排。

## 验证状态
Swift 语法解析、macOS SDK 类型检查与排程冒烟测试通过；generic iOS Debug、Release 及 iPhone 17 Pro 模拟器 Debug 构建通过。模拟器中验证了首页、设置、确认和撤销、历史、延后，以及后台通知送达和通知的“已打卡”操作。带图标的未签名 IPA 位于 `build/OffWorkBell-unsigned-icon.ipa`，zip 完整性检查通过。快捷指令实际联动、锁屏及延后通知操作、真机运行和 iLoader/SideStore 签名安装仍待验证。

## 快捷指令联动
在 iPhone 的快捷指令 App 中先创建好打卡快捷指令。在下班铃的“提醒设置”中填写该快捷指令的准确名称并保存，首页点“去打卡（快捷指令）”启动它。启动不代表打卡成功；确认考勤系统已打卡后，再回到下班铃手动点“已打卡”停止当天提醒。若快捷指令不存在或执行失败，请在快捷指令 App 中检查名称和运行情况。

联动尚待 iOS 实机验证：测试空名称、中文及特殊字符名称、不存在的名称、运行后返回 App 和手动确认；确认通知不会因启动快捷指令而提前取消。

## 后续验证
1. 安装 Xcode 的 iOS 平台后，打开工程，选择模拟器构建运行；真机验证时在 Signing & Capabilities 选择个人团队和唯一 Bundle ID。
2. 允许/拒绝通知，检查首页及系统设置提示。将开始时间设为数分钟后，验证前台、后台、锁屏和退出 App 后的通知；忽略通知后验证后续提醒。
3. 长按通知测试“已打卡”取消当天后续提醒；撤销确认后检查剩余提醒；测试“20分钟后提醒”、最晚时间、跨日恢复、工作日和总开关。
4. 重启 App 检查设置与历史持久化，检查时间/时区变化及通知队列补充。测试通过后再按所用签名与 SideStore 流程生成和安装 IPA。

`Tests/PlannerSmoke.swift` 是 macOS 排程冒烟检查，不替代 iOS 用户通知的实机测试。测试程序需放在带 Bundle ID 的临时 app 包内运行，因为 UserNotifications 需要 bundle 身份。

## 未签名 IPA 打包
在工程目录执行：
```
xcodebuild -project OffWorkBell.xcodeproj -scheme OffWorkBell -configuration Release -sdk iphoneos -archivePath "$PWD/build/OffWorkBell.xcarchive" CODE_SIGNING_ALLOWED=NO archive
mkdir -p build/ipa/Payload
cp -R build/OffWorkBell.xcarchive/Products/Applications/OffWorkBell.app build/ipa/Payload/
(cd build/ipa && zip -r ../OffWorkBell-unsigned.ipa Payload)
```
此包没有签名。将其传到 iPhone 的文件中，通过 SideStore 导入并用自己的 Apple ID 重新签名安装；按 SideStore 要求配置并定期刷新签名。不要在工程或此说明中保存 Apple ID 凭据。侧载结果仍需验证。
