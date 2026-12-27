# 小栗毛团 · Xiaoli

一团住在 Mac 桌边的绒毛。睡着时会慢慢摊开，醒来时会歪着脑袋看你。鼠标轻轻来回拂过，它就眯起眼睛往手心靠。

![小栗睡醒、跳一下和被抚摸的六秒动画](Assets/xiaoli.gif)

## 在 Mac 上运行

需要支持 Metal 的 Mac、macOS 13 或更新版本，以及可用的 Swift 编译器。可以使用 Apple 的 Command Line Tools。在 Apple Silicon、macOS 26 和 Swift 6.3 上测试过。

```sh
git clone https://github.com/zoeyz3/xiaoli-desktop-pet.git
cd xiaoli-desktop-pet
./build.sh
open build/小栗毛团.app
```

构建脚本使用本机工具编译和本地签名。第一次打开时，小栗会出现在桌面右下角，控制菜单在屏幕顶部的「毛团」里。也可以把生成的 App 拷贝到应用程序目录。

## 和它相处

| 动作 | 小栗会怎么做 |
| --- | --- |
| 鼠标掠过 | 视线跟过来 |
| 不按键，在脑袋上左右轻扫 | 绒毛倒下去，眼睛眯起来，向摸过的方向蹭 |
| 点一下 | 先蹲下，再跳起来 |
| 按住拖动 | 跟着手走，放下时轻轻回弹 |
| 暂时不动它 | 呼吸、眨眼、自己在附近挪几步，累了打盹 |

右键或点菜单栏「毛团」可以叫醒、打盹、调整大小、回到角落、开关散步和退出。尺寸有迷你、小号、中号和大号四档，默认是小号。开启鼠标穿透后，可以从菜单栏恢复。

## 这版做了什么

![同一只毛团的三种表情](Assets/poses.png)

- Swift 和 AppKit 负责透明悬浮窗、拖动与屏幕边界。仅在窗口附近做命中判断，不需要辅助功能或录屏权限。
- Metal 实时绘制 29,800 根毛丝。分层模拟底绒、长毛和外沿卷毛，结合触摸、呼吸、视线和重力更新。小窗口先以两倍分辨率渲染，再缩回显示尺寸。
- 配置只保存在本机，包括拖到的位置、大小和散步开关。应用离线运行，不采集屏幕或键盘内容。
- 当前版本专注于毛团的外观和桌面动作。聊天、照片投喂及跨天成长未集成。

## 验证与预览

运行独立的动作测试，或用项目的 Metal 渲染器导出三种姿态。

```sh
mkdir -p build
swiftc Motion.swift PuffMetal.swift MotionTests.swift -o build/check
./build/check
swiftc -O Motion.swift PuffMetal.swift Preview.swift -o build/preview
./build/preview build/poses.png
```

预览使用与桌面窗口相同的着色器。要输出 6 秒动画的 144 帧透明 PNG，先建立目录，再运行 `./build/preview --frames build/frames`。
