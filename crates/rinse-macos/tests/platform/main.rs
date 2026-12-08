//! `rinse-macos` 的集成测试：全部通过公开 API 使用本 crate 与 `rinse-core` 契约。
//!
//! 按被测主题分模块，编成同一个测试二进制（共用 `support` 里的夹具，也只链接一次）：
//!
//! - `walkers`：快/慢两个遍历器在同一份 fixture 上逐项一致，以及各自的边界语义；
//! - `targets`：目标表的允许域护栏、面板归属与按目录展开；
//! - `bundles`：`Info.plist` 解析的成功与失败路径；
//! - `uninstall`：残留候选的精确匹配与报告内容；
//! - `stats`：真机读数的自洽性。这一组读的是当前机器的实时状态，只断言
//!   恒成立的关系（范围、求和），不断言具体数值。

#![expect(
    clippy::expect_used,
    reason = "辅助函数里的前置条件不成立时测试没有继续的意义"
)]

mod bundles;
mod stats;
mod support;
mod targets;
mod uninstall;
mod uninstall_fixture;
mod uninstall_scan;
mod walkers;
