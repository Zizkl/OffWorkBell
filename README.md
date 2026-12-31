# 下班铃

个人 iOS 下班打卡提醒工具。工程：`OffWorkBell.xcodeproj`；目标 iOS 16.0 或更高。SwiftUI + UserNotifications + UserDefaults，无服务器、账户或网络依赖。

## 使用
首次打开后允许通知。在首页添加任务，分别设置名称、时间、间隔、工作日、开关和可选快捷指令。默认周一至周五 18:45 开始，每 20 分钟提醒，最晚 23:00。各任务可独立确认、撤销、延后和查看历史；确认仅记录用户的手动状态，不代表考勤系统返回结果。旧版单任务设置与记录会迁移为一个任务。

## 排程边界
各任务的候选通知合并后按时间排序，整个 App 最多保留最近的 60 条一次性本地通知，而不是每个任务各 60 条。任务越多或间隔越短，覆盖的未来天数越少；同一时刻超过容量时部分通知可能未排入。启动、回到前台或交互时会补充排程，因此请定期打开 App。通知权限关闭、专注模式或系统策略可能影响展示。延后从点击时刻起算，后续按设置间隔继续，但不超过当日最晚时间；跨日恢复正常计划。时区或日期变化后应打开 App 刷新。

## 验证状态
多任务版已通过 Swift 类型检查、generic iOS Debug 和 iOS Simulator Debug 构建，以及 macOS 临时 app bundle 内的排程、迁移、独立状态与动作路由冒烟测试。旧单任务版本曾在 iPhone 17 Pro 模拟器验证通知和确认；多任务版的实际通知、交互、快捷指令和真机仍需验证。现有未签名 IPA 是旧版，不含本次多任务更改。

## 快捷指令联动
在 iPhone 的快捷指令 App 中创建好打卡快捷指令，在对应任务的设置中填写其准确名称并保存，再从该任务启动。启动快捷指令不表示打卡成功；确认考勤系统成功后，仍需返回下班铃手动确认。名称不存在或执行失败时，请在快捷指令 App 中检查。实际联动尚需在 iOS 真机验证。

## 后续验证
验证多任务新增、编辑、删除、独立确认和延后，以及旧版数据迁移。测试两个任务的通知送达和动作路由、前台后台及锁屏、权限拒绝、时间和时区变化、快捷指令真实启动，并检查长时间未打开后的排程边界。真机测试和签名安装需要用户的设备与签名方式。

`Tests/PlannerSmoke.swift` 是 macOS 模型冒烟测试，不替代 iOS 通知或真机测试；测试程序需放在有 Bundle ID 的临时 app 包内运行，因为 UserNotifications 需要 bundle 身份。

## 未签名 IPA 打包
在工程目录执行：
```
xcodebuild -project OffWorkBell.xcodeproj -scheme OffWorkBell -configuration Release -sdk iphoneos -archivePath "$PWD/build/OffWorkBell.xcarchive" CODE_SIGNING_ALLOWED=NO archive
mkdir -p build/ipa/Payload
cp -R build/OffWorkBell.xcarchive/Products/Applications/OffWorkBell.app build/ipa/Payload/
(cd build/ipa && zip -r ../OffWorkBell-unsigned.ipa Payload)
```
此包没有签名。将其传到 iPhone 的文件中，通过 SideStore 导入并用自己的 Apple ID 重新签名安装；按 SideStore 要求配置并定期刷新签名。不要在工程或此说明中保存 Apple ID 凭据。侧载结果仍需验证。
