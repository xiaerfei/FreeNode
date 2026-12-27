# FreeNode

绘图工具：在 Mac 上手绘逻辑图，画完直接把图片发给别人。原生 macOS 应用，要求 macOS 14 及以上，数据只存在本机。

## 构建

```bash
xcodebuild -project FreeNode.xcodeproj -scheme FreeNode -configuration Release -derivedDataPath build build
```

产物在 `build/Build/Products/Release/FreeNode.app`，拖进「应用程序」即可。也可以直接用 Xcode 打开 `FreeNode.xcodeproj` 运行。

工程文件由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成，增删源文件或改配置后执行 `xcodegen generate`。

## 画图

| 工具 | 快捷键 | 说明 |
| --- | --- | --- |
| 选择 | V | 移动、缩放、框选；双击图形或箭头写字，双击空白处新建文字 |
| 画笔 | P | 画完先别松手，停顿约半秒，方框、椭圆、菱形、直线、箭头会变规整 |
| 荧光笔 | H | |
| 橡皮 | E | 擦掉碰到的整个元素 |
| 矩形 / 椭圆 / 菱形 | R / O / D | 画完直接打字；按住 ⇧ 画正方形或圆 |
| 箭头 / 直线 | A / L | 端点落在图形上会吸附，移动图形时跟着走；按住 ⇧ 锁定角度 |
| 文字 | T | Esc 或 ⌘↩ 结束输入 |

- 颜色：数字键 1 至 6。
- 平移：双指滑动，或按住空格拖动。缩放：双指捏合，或 ⌘ 加滚轮。⌘0 恢复 100%，⌘9 显示全部。
- 数位板支持压感；鼠标和触控板按速度模拟笔锋。

## 在截图上标注

- ⌘V 粘贴截图，或把图片文件拖进画布。截图过大时会缩小到窗口内，导出时仍按原始清晰度。
- 用画笔、箭头、方框直接画在上面，橡皮只擦标注，不会擦掉截图。
- 单击截图会连同画在上面的标注一起选中，移动、缩放、复制都一起处理；双击只选截图本身。截图外的说明文字需要框选。
- 图片存放在 `.freenode` 文件内，不依赖原文件。含图片的画板需要 0.2.0 及以上版本打开。

## 分享

- **⌘C 或工具栏「复制图片」**：有选中则复制选中部分，否则复制整张图。粘贴到聊天工具里是图片，粘贴回 FreeNode 仍可编辑。
- **工具栏「共享」**：通过系统共享菜单发送 PNG。
- **⌘E / ⇧⌘E**：导出 PNG / PDF。
- 对方也装了 FreeNode 时，可以直接发 `.freenode` 文件继续编辑。

## 代码结构

- `Sources/Model`：元素、几何、命中、连线吸附、手绘识别
- `Sources/Canvas`：画布交互与渲染
- `Sources/Document`：文档读写、窗口、导出与共享
- `Sources/UI`、`Sources/App`：工具条、菜单与启动
