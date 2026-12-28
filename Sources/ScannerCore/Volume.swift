import Foundation

public struct Volume: Equatable {
    public let path: String
    public let name: String
    public let total: Int64
    public let free: Int64
    public let isInternal: Bool
    public let isLocal: Bool
    public var used: Int64 { max(0, total - free) }

    private static let keys: Set<URLResourceKey> = [
        .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        .volumeIsInternalKey, .volumeIsLocalKey,
    ]

    public init?(path: String) {
        // 容量は URL にキャッシュされるため、毎回新しい URL から読む。
        guard let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: Self.keys),
              let total = v.volumeTotalCapacity, total > 0 else { return nil }
        self.path = path
        name = v.volumeName ?? path
        self.total = Int64(total)
        free = Int64(v.volumeAvailableCapacity ?? 0)
        isInternal = v.volumeIsInternal ?? false
        isLocal = v.volumeIsLocal ?? true
    }

    public static func mounted() -> [Volume] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                               options: [.skipHiddenVolumes]) ?? [])
            .compactMap { Volume(path: $0.path) }
    }
}
