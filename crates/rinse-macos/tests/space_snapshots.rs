//! `diskutil apfs listSnapshots -plist` 的确定性解析测试。

use rinse_core::space::SpaceSnapshotKind;
use rinse_macos::parse_diskutil_snapshots_plist;

const FIXTURE: &[u8] = br#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Snapshots</key>
  <array>
    <dict>
      <key>SnapshotName</key>
      <string>com.apple.TimeMachine.2026-12-13-120000.local</string>
      <key>SnapshotUUID</key>
      <string>11111111-1111-1111-1111-111111111111</string>
      <key>SnapshotXID</key>
      <integer>10</integer>
      <key>Purgeable</key>
      <true/>
    </dict>
    <dict>
      <key>SnapshotName</key>
      <string>com.apple.TimeMachine.2026-12-12-080000.local</string>
      <key>SnapshotUUID</key>
      <string>22222222-2222-2222-2222-222222222222</string>
      <key>SnapshotXID</key>
      <integer>20</integer>
    </dict>
    <dict>
      <key>SnapshotName</key>
      <string>com.apple.os.update-123</string>
      <key>SnapshotUUID</key>
      <string>33333333-3333-3333-3333-333333333333</string>
      <key>SnapshotXID</key>
      <integer>30</integer>
    </dict>
    <dict>
      <key>SnapshotName</key>
      <string>com.apple.TimeMachine.2026-12-10-120000.local; rm -rf /</string>
      <key>SnapshotUUID</key>
      <string>44444444-4444-4444-4444-444444444444</string>
      <key>SnapshotXID</key>
      <integer>40</integer>
    </dict>
  </array>
</dict>
</plist>
"#;

#[test]
fn parses_time_machine_and_system_update_snapshots() {
    let report = parse_diskutil_snapshots_plist("/", FIXTURE).expect("fixture should parse");
    assert!(report.apfs_supported);
    assert_eq!(report.mount_point, "/");
    assert_eq!(report.snapshots.len(), 4);
    let newest = &report.snapshots[0];
    assert_eq!(newest.kind, SpaceSnapshotKind::TimeMachine);
    assert!(newest.created_unix.is_some());
    assert_eq!(
        newest.reference_command.as_deref(),
        Some("tmutil deletelocalsnapshots 2026-12-13-120000")
    );
    assert!(newest.purgeable);
    let update = report
        .snapshots
        .iter()
        .find(|snapshot| snapshot.kind == SpaceSnapshotKind::SystemUpdate)
        .expect("system update snapshot");
    assert_eq!(update.reference_command, None);
    assert_eq!(update.kind_label, "系统更新");
    let injected = report
        .snapshots
        .iter()
        .find(|snapshot| snapshot.uuid.starts_with("4444"))
        .expect("injected snapshot");
    assert_eq!(injected.reference_command, None);
    assert_eq!(injected.created_unix, None);
}

#[test]
fn empty_snapshot_array_is_a_supported_empty_report() {
    let bytes = br#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Snapshots</key><array/></dict></plist>"#;
    let report =
        parse_diskutil_snapshots_plist("/System/Volumes/Data", bytes).expect("empty fixture");
    assert!(report.apfs_supported);
    assert!(report.snapshots.is_empty());
    assert_eq!(report.mount_point, "/System/Volumes/Data");
}
