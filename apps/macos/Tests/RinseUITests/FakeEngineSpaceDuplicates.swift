import Foundation

@testable import RinseContract

extension FakeEngine {
    func startSpaceDuplicates(
        sessionId: String,
        minBytes: UInt64
    ) async throws -> SpaceDuplicateSnapshot {
        throw FakeEngineFailure("未配置重复文件查重")
    }

    func pollSpaceDuplicates(sessionId: String) async throws -> SpaceDuplicateSnapshot {
        throw FakeEngineFailure("未配置重复文件轮询")
    }

    func cancelSpaceDuplicates(sessionId: String) async throws -> SpaceDuplicateSnapshot {
        throw FakeEngineFailure("未配置重复文件取消")
    }
}

extension MockSpaceEngine {
    func startSpaceDuplicates(
        sessionId: String,
        minBytes: UInt64
    ) async throws -> SpaceDuplicateSnapshot {
        throw FakeEngineFailure("未配置重复文件查重")
    }

    func pollSpaceDuplicates(sessionId: String) async throws -> SpaceDuplicateSnapshot {
        throw FakeEngineFailure("未配置重复文件轮询")
    }

    func cancelSpaceDuplicates(sessionId: String) async throws -> SpaceDuplicateSnapshot {
        throw FakeEngineFailure("未配置重复文件取消")
    }
}
