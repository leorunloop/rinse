import Combine
import SwiftUI

#if DEBUG
    /// 调试期热更新广播订阅器：收到 `INJECTION_BUNDLE_NOTIFICATION` 后递增值，驱动视图增量重绘。
    @MainActor
    final class HotReloadObserver: ObservableObject {
        static let shared = HotReloadObserver()

        @Published private(set) var generation = 0
        private var cancellable: AnyCancellable?

        private init() {
            cancellable = NotificationCenter.default
                .publisher(for: Notification.Name("INJECTION_BUNDLE_NOTIFICATION"))
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.generation += 1
                }
        }
    }

    /// 调试期热更新观察属性包装器（Release 下编译为零开销空占位）。
    @propertyWrapper
    @MainActor
    struct ObserveInjection: DynamicProperty {
        @ObservedObject private var observer = HotReloadObserver.shared

        init() {}

        var wrappedValue: Int { observer.generation }
    }

    extension View {
        /// Debug 下以类型擦除包裹视图层级，防止热更增删子视图导致泛型签名冲突。
        func enableInjection() -> some View {
            _ = HotReloadObserver.shared
            return AnyView(self)
        }
    }
#else
    @propertyWrapper
    @MainActor
    struct ObserveInjection: DynamicProperty {
        init() {}

        var wrappedValue: Int { 0 }
    }

    extension View {
        @inlinable @inline(__always)
        func enableInjection() -> Self { self }
    }
#endif
