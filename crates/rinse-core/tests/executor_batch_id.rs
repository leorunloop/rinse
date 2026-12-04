//! `make_batch_id`：同一秒内多次调用也绝不撞名，且始终满足文件名安全字符集。
//!
//! 这两条是 journal 不被覆盖的前提。直接对着生成器测，比只经由 `apply` 更早暴露回归：
//! 序号一旦被改成取模或固定宽度截断，这里会立刻炸出来。

/// 批次 id 必须仍满足文件名安全字符集（它要直接拼进 `<batch_id>.json`）。
#[test]
fn batch_ids_stay_filesystem_safe() {
    let id = rinse_core::executor::make_batch_id(1_796_355_996);
    assert!(
        rinse_core::executor::is_valid_batch_id(&id),
        "id 非法：{id}"
    );
    assert!(id.len() <= 128);
}

/// 同一秒内连续取批次 id 也必须两两不同。
///
/// `executor_apply.rs` 里的 `same_second_batches_do_not_collide` 只覆盖两次调用；
/// 这里把计数器直接压到更多次，钉住「序号单调递增、绝不回绕」。
#[test]
fn batch_ids_are_unique_within_one_second() {
    let mut ids = std::collections::HashSet::new();
    for _ in 0..1_000 {
        let id = rinse_core::executor::make_batch_id(1_796_355_996);
        assert!(
            rinse_core::executor::is_valid_batch_id(&id),
            "id 非法：{id}"
        );
        assert!(ids.insert(id.clone()), "同一秒内出现重复 id：{id}");
    }
}
