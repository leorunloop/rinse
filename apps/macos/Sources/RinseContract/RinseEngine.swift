/// 界面需要内核提供的能力。
///
/// 真实实现经由 C ABI 调用 Rust（`RinseBridge` 模块的 `RustEngine`）；测试里换成内存里的假实现。
/// 调用方不用关心线程：实现负责把阻塞的调用挪到后台，并让必须排队的调用排好队。
package protocol RinseEngine: Sendable {
    /// 确认内核与本 App 编译时假定的接口对得上。
    ///
    /// - Throws: 对不上时抛出说明原因的错误；此后不应再调用其他入口。
    func checkCompatibility() throws

    /// 读一次瞬时系统状态：磁盘、内存、完全磁盘访问。`cpu` 恒为 `nil`，也不影响 ``sample()`` 的窗口。
    func status() async throws -> StatusReport

    /// 读一次带 CPU 的系统状态，给按固定节奏轮询的界面用。
    ///
    /// CPU 使用率是「距上一次调用」这段窗口内的：第一次调用、间隔太短或太长时为 `nil`。
    func sample() async throws -> StatusReport

    /// 扫描并裁定，产出清理计划。可能持续数十秒，中途不能取消。
    func scan(_ request: ScanRequest) async throws -> Plan

    /// 执行一次清理：把请求里的项目逐一移入系统废纸篓。
    ///
    /// 内核先落盘 journal 再动文件；落盘失败时整批中止且零文件被改动。
    /// 单条失败不会抛错，而是以 `skipped` / `failed` 出现在返回的 `outcomes` 里。
    func apply(_ request: ApplyRequest) async throws -> ApplyReport

    /// 撤销一个批次：按 journal 逆序把文件放回原路径。
    ///
    /// 原路径若已被应用重建，内核会安全跳过而不覆盖。
    func rollback(_ request: RollbackRequest) async throws -> RollbackReport
}
