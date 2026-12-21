# 严格三问 · 每类 top12 选择结果

- 输入：345 类 × 前 24 = 8,280 张；严格三问全部完成，0 失败
- 选择：每类 top12，共 **4140 张 / 176982 点 / 764445 B**
- 综合分均值 0.638，最低 0.145
- top12 中 `depicts<0.5`：581 张；`scribble` 33 张；`major_missing` 22 张
- top12 全过硬门槛（depicts≥0.5 且 contour 非 scribble/major_missing）的类别：205 / 345
- 0 张过门槛的类别：blueberry, camouflage, keyboard, ocean, police car, pool, snowflake
- 原 FEATURED #0 仍在 top12 的类别：168 / 345

## 最弱的 top12 类别

| 类别 | 均分 | 最低分 | 过硬门槛 |
|---|---:|---:|---:|
| ocean | 0.175 | 0.145 | 0/12 |
| snowflake | 0.223 | 0.188 | 0/12 |
| animal migration | 0.361 | 0.242 | 3/12 |
| toe | 0.396 | 0.312 | 2/12 |
| nose | 0.400 | 0.266 | 2/12 |
| knee | 0.401 | 0.299 | 3/12 |
| skyscraper | 0.402 | 0.301 | 2/12 |
| camouflage | 0.420 | 0.321 | 0/12 |
| police car | 0.424 | 0.351 | 0/12 |
| blueberry | 0.432 | 0.363 | 0/12 |
| pool | 0.448 | 0.404 | 0/12 |
| finger | 0.460 | 0.412 | 3/12 |
| hexagon | 0.466 | 0.299 | 7/12 |
| The Great Wall of China | 0.471 | 0.335 | 1/12 |
| The Mona Lisa | 0.471 | 0.412 | 1/12 |

## 说明

- `index` 是选择前当前库的索引；候选库按 rank 重排。
- 已替换 `assets/doodles/library.bin` / `index.json`，DQD1 回读 4,140 张、176,982 点。
