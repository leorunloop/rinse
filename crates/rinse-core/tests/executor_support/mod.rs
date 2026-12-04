//! 执行器测试的共用夹具模块。
//!
//! 放在 `tests/executor_support/` 而不是 `tests/*.rs`：后者会被 Cargo 当成独立的
//! 测试二进制去编译，里面的 `pub` 项不会转发给别的测试文件。

pub mod fixture;
