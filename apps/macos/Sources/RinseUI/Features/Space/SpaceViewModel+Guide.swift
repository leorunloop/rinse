import Foundation
import RinseContract

extension SpaceViewModel {
    /// 触发受保护目录的引导。
    package func guide(_ target: SpaceGuideTarget) {
        guard target != .unknown else { return }
        onGuide?(target)
    }
}
