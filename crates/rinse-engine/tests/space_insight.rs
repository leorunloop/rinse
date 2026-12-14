//! 端到端：完成一次真实只读扫描后，空间诊断仍能返回有效摘要。

#![allow(
    clippy::expect_used,
    reason = "集成测试的前提无法建立时直接失败，避免把错误吞成跳过"
)]

use std::fs;
use std::path::PathBuf;
use std::thread;
use std::time::{Duration, Instant};

use rinse_core::space::{SpaceScanScope, SpaceScanStatus};
use rinse_engine::{free_space_session, get_space_insight, poll_space_scan, start_space_scan};

#[test]
fn completed_scan_produces_a_deterministic_insight() {
    let root = std::env::temp_dir().join(format!("rinse-insight-{}", std::process::id()));
    let media = root.join("Media");
    fs::create_dir_all(&media).expect("创建夹具目录");
    fs::write(media.join("clip.bin"), vec![7_u8; 32 * 1024]).expect("写入夹具文件");
    let response = start_space_scan(SpaceScanScope::CustomPath {
        path: PathBuf::from(&root),
    })
    .expect("启动扫描");
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        let snapshot = poll_space_scan(&response.session_id).expect("轮询扫描");
        if snapshot.status == SpaceScanStatus::Completed {
            break;
        }
        assert_eq!(
            snapshot.status,
            SpaceScanStatus::Scanning,
            "{:?}",
            snapshot.error
        );
        assert!(Instant::now() < deadline, "扫描超时");
        thread::sleep(Duration::from_millis(20));
    }
    let insight = get_space_insight(&response.session_id).expect("生成诊断");
    assert!(!insight.headline.is_empty());
    assert!(!insight.notes.is_empty());
    assert_eq!(insight.policy, "heuristic");
    free_space_session(&response.session_id).expect("释放会话");
    fs::remove_dir_all(root).expect("清理夹具");
}
