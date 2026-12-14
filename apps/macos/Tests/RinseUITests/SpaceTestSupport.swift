import Foundation

/// 跨文件共享的副作用计数器。
@MainActor
final class MutationCounter {
    private(set) var value = 0

    func increment() {
        value += 1
    }
}
