# 美术素材说明

本目录的 25 个 SVG 均为本项目手写生成，无外部图片、字体或 URL 依赖；仅使用 SVG 1.1 基础特性（`linearGradient` / `radialGradient` / 圆角矩形 / 描边 / 透明度），未使用 `filter`、`mask`、`clipPath`、`<image>`、`<text>`，可被 Godot 4.7 的 SVG 导入器直接导入。

## 文件清单

| 路径 | viewBox | 说明 |
| --- | --- | --- |
| `tiles/floor.svg` | 0 0 64 64 | 浅木色地板，四周 1px 透明内边距，按 64px 步进铺格自然形成 2px 缝 |
| `tiles/floor_alt.svg` | 0 0 64 64 | 略深一档的交替地板，几何与 floor 完全一致 |
| `tiles/wall.svg` | 0 0 64 64 | 蓝灰砖墙，带顶高光、砖缝与磨损点 |
| `tiles/target.svg` | 0 0 64 64 | 透明底青色发光目标环（光晕 / 主环 / 内环 / 菱形 / 小点） |
| `tiles/crate.svg` | 0 0 64 64 | 透明底木箱，含 4px 边距、内部底部投影、X 形斜撑与四角金属包边 |
| `tiles/player.svg` | 0 0 64 64 | 透明底 Q 版人物：黄帽、蓝工装、正脸，含内部椭圆投影 |
| `logo.svg` | 0 0 96 96 | 标题栏 logo：深蓝圆角底 + 琥珀环 + 木箱 + 星芒 |
| `icon.svg` | 0 0 256 256 | 应用图标：深蓝底 + 青色目标环 + 木箱；已在 `project.godot` 引用 |
| `bg.svg` | 0 0 1600 1000 | 全屏背景：深蓝渐变 + 琥珀/青绿径向光晕 + 网格/等高线/目标环/木箱轮廓暗纹，无文字 |
| `icons/tool_*.svg` | 0 0 24 24 | 编辑器工具图标：floor / wall / void / player / box / target / eraser |
| `icons/search.svg` 等 | 0 0 24 24 | 通用图标：search、folder、play、save、check、undo、redo、edit、trash |

## 使用约定

- **绘制叠放顺序（底 → 顶）**：`floor` / `floor_alt` → `target` → `crate` → `player`。目标环是透明发光环，必须在地板之上、箱子与人物之下。
- **地板交替**：按 `(列 + 行) % 2` 选择 `floor` / `floor_alt`，两者几何完全一致。
- 所有地块已自带 1px 内边距（箱子与人物自带透明边距），按格子尺寸整格绘制即可，无需再额外缩放。
- 高亮目标点时可直接在同一格再叠一个 `target` 并调整 `modulate.a` / `scale`。
- 图标为 `fill="none"` + 约 1.9 的描边、圆头圆角，建议按 20–24 px 绘制；`undo` / `redo` 为镜像一对。
- `bg.svg` 的 `preserveAspectRatio="xMidYMid slice"` 对应 Godot `TextureRect` 的 `EXPAND_IGNORE_SIZE` + `STRETCH_KEEP_ASPECT_COVERED`。
