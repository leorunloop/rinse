import RinseContract

extension SpaceViewModel {
    /// 当前页面状态。
    package enum Phase: Equatable, Sendable {
        /// 尚未扫描。
        case intro
        /// 正在扫描。
        case scanning
        /// 已有结果，可浏览。
        case browsing
        /// 扫描或查询失败。
        case failed(String)
    }

    /// 结果区的多种视角。
    package enum Mode: String, CaseIterable, Identifiable, Sendable {
        /// 目录透视。
        case directory
        /// 大文件。
        case largeFiles
        /// 久未变动。
        case staleFiles
        /// 安装包与归档。
        case installersArchives
        /// 构建产物。
        case buildArtifacts
        /// 媒体与工程。
        case mediaProjects
        /// 模型与镜像。
        case modelImages
        /// 重复文件。
        case duplicates

        package var id: Self { self }

        /// 紧凑分段控件上的标题。
        package var title: String {
            switch self {
            case .directory: "目录透视"
            case .largeFiles: "大文件"
            case .staleFiles: "久未变动"
            case .installersArchives: "安装包"
            case .buildArtifacts: "构建产物"
            case .mediaProjects: "媒体与工程"
            case .modelImages: "模型与镜像"
            case .duplicates: "重复文件"
            }
        }

        /// 对应的 FFI 切片类型；目录视角没有切片。
        package var sliceKind: SpaceSliceKind? {
            switch self {
            case .directory: nil
            case .largeFiles: .largeFiles
            case .staleFiles: .staleFiles
            case .installersArchives: .installersArchives
            case .buildArtifacts: .buildArtifacts
            case .mediaProjects: .mediaProjects
            case .modelImages: .modelImages
            case .duplicates: nil
            }
        }
    }
}
