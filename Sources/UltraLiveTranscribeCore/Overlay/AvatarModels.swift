import Foundation

/// How the overlay decides where the co-host avatar stands.
public enum AvatarPlacement: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Score the free space of the canvas and stand in the emptiest spot.
    case auto
    /// Hang out next to the chat zone.
    case chat
    /// Hang out next to the streamer/facecam zone.
    case host
    /// Stay next to the co-host panel.
    case panel
    /// Stay exactly where the user parked it.
    case fixed

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: "Auto (free space)"
        case .chat: "Beside chat"
        case .host: "Beside me"
        case .panel: "Beside panel"
        case .fixed: "Fixed spot"
        }
    }

    public var detail: String {
        switch self {
        case .auto: "Finds the emptiest part of the scene and moves when the layout changes."
        case .chat: "Stands next to the chat zone and only leaves to deliver a question."
        case .host: "Stands next to your facecam zone and only leaves to deliver a question."
        case .panel: "Stays with the co-host panel."
        case .fixed: "Stays at the spot you dragged it to."
        }
    }
}

/// A rectangle of the OBS canvas that is already occupied — chat, a facecam,
/// or anything else the avatar must not stand on top of. All values are
/// fractions of the canvas so a scene stays correct at any output resolution.
public struct AvatarZone: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var enabled: Bool

    public init(
        x: Double = 0,
        y: Double = 0,
        width: Double = 0.2,
        height: Double = 0.4,
        enabled: Bool = true
    ) {
        self.x = AvatarStyle.clampFraction(x, fallback: 0)
        self.y = AvatarStyle.clampFraction(y, fallback: 0)
        self.width = min(max(width.isFinite ? width : 0.2, 0.03), 1)
        self.height = min(max(height.isFinite ? height : 0.4, 0.03), 1)
        self.enabled = enabled
    }
}

/// The direction the character is drawn facing in a sprite sheet. The overlay
/// mirrors a frame only when the avatar is travelling the other way, so a sheet
/// drawn facing left must say so or every walk plays backwards.
public enum AvatarSheetFacing: String, CaseIterable, Codable, Sendable, Identifiable {
    case left
    case right

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .left: "Faces left"
        case .right: "Faces right"
        }
    }
}

/// Frame layout of a sprite sheet. Cells are numbered left to right, top to
/// bottom, so cell `n` sits at column `n % columns`, row `n / columns`.
public struct AvatarSheet: Codable, Equatable, Sendable {
    public static let columnRange = 1...12
    public static let rowRange = 1...12

    public var columns: Int
    public var rows: Int
    /// Pose name to the cell indices that make up that pose's loop.
    public var poses: [String: [Int]]
    /// Which way the artwork points before any mirroring.
    public var facing: AvatarSheetFacing
    /// Bumped whenever the underlying file changes so the page reloads it.
    public var revision: Int

    public init(
        columns: Int = 6,
        rows: Int = 5,
        poses: [String: [Int]]? = nil,
        facing: AvatarSheetFacing = .right,
        revision: Int = 1
    ) {
        self.facing = facing
        let clampedColumns = min(max(columns, Self.columnRange.lowerBound), Self.columnRange.upperBound)
        let clampedRows = min(max(rows, Self.rowRange.lowerBound), Self.rowRange.upperBound)
        self.columns = clampedColumns
        self.rows = clampedRows
        self.revision = max(1, revision)
        let cellCount = clampedColumns * clampedRows
        let resolved = poses ?? Self.defaultPoses(columns: clampedColumns, rows: clampedRows)
        self.poses = Self.sanitized(resolved, cellCount: cellCount)
    }

    /// Pose names the overlay knows how to play. Anything else in a sheet
    /// description is ignored so a hand-written sidecar cannot inject keys.
    public static let poseNames = [
        "idle", "walk", "talk", "wave", "point", "cheer", "approve", "shock", "side", "back",
    ]

    /// Both reference sheets share the same row grammar: a turnaround row, a
    /// gesture row, a walk cycle, then extra expression rows. That is enough to
    /// derive a usable mapping for any sheet drawn the same way, and a sidecar
    /// JSON file can override every entry.
    public static func defaultPoses(columns: Int, rows: Int) -> [String: [Int]] {
        let cellCount = max(1, columns * rows)
        func cell(_ column: Int, _ row: Int) -> Int {
            let clampedColumn = min(max(column, 0), columns - 1)
            let clampedRow = min(max(row, 0), rows - 1)
            return min(clampedRow * columns + clampedColumn, cellCount - 1)
        }
        func row(_ index: Int) -> [Int] {
            let clamped = min(max(index, 0), rows - 1)
            return (0..<columns).map { cell($0, clamped) }
        }

        let gestureRow = min(1, rows - 1)
        let idle = cell(0, gestureRow)
        var poses: [String: [Int]] = [
            "idle": [idle],
            "talk": [idle],
            "walk": rows > 2 ? row(2) : [idle],
            "cheer": [cell(1, gestureRow)],
            "wave": [cell(2, gestureRow)],
            "approve": [cell(3, gestureRow)],
            "point": [cell(4, gestureRow)],
            "side": [cell(2, 0)],
            "back": [cell(3, 0)],
        ]
        poses["shock"] = columns > 5 ? [cell(5, gestureRow)] : poses["cheer"]
        return poses
    }

    /// Drops unknown pose names and out-of-range cells so a malformed sidecar
    /// file can never point the overlay at a frame the sheet does not contain.
    public static func sanitized(_ poses: [String: [Int]], cellCount: Int) -> [String: [Int]] {
        var result: [String: [Int]] = [:]
        for name in poseNames {
            guard let frames = poses[name] else { continue }
            let valid = frames.filter { $0 >= 0 && $0 < cellCount }
            guard !valid.isEmpty else { continue }
            result[name] = Array(valid.prefix(24))
        }
        if result["idle"] == nil { result["idle"] = [0] }
        if result["talk"] == nil { result["talk"] = result["idle"] }
        if result["walk"] == nil { result["walk"] = result["idle"] }
        return result
    }
}

/// Everything the overlay page needs to draw and place the co-host avatar.
/// Deliberately carries no filesystem path: the sprite sheet is served by the
/// overlay server, so the browser page never learns where the file lives.
public struct AvatarStyle: Codable, Equatable, Sendable {
    public static let scaleRange = 0.4...2.0
    public static let frameRateRange = 4...30

    public var enabled: Bool
    public var placement: AvatarPlacement
    /// Anchor used by `.fixed`, and the starting point for every other mode.
    public var homeX: Double
    public var homeY: Double
    public var scale: Double
    /// Render ticks per second for the avatar loop. The jointed stand-in is
    /// procedural so it wants a smoother rate than hand-drawn cells, which
    /// advance on their own 12-per-second clock.
    public var frameRate: Int
    public var speechBubbles: Bool
    /// Walk to the co-host panel and hand over the new question on arrival.
    public var deliversToPanel: Bool
    /// Point at the caption box or the panel when something changes there.
    public var gestures: Bool
    public var chatZone: AvatarZone
    public var hostZone: AvatarZone
    /// Present only when a sprite sheet is configured; otherwise the page
    /// draws its built-in vector stand-in.
    public var sheet: AvatarSheet?

    public init(
        enabled: Bool = false,
        placement: AvatarPlacement = .auto,
        homeX: Double = 0.86,
        homeY: Double = 0.74,
        scale: Double = 1,
        frameRate: Int = 20,
        speechBubbles: Bool = true,
        deliversToPanel: Bool = true,
        gestures: Bool = true,
        chatZone: AvatarZone = AvatarZone(x: 0.01, y: 0.05, width: 0.19, height: 0.5),
        hostZone: AvatarZone = AvatarZone(x: 0.02, y: 0.58, width: 0.24, height: 0.38),
        sheet: AvatarSheet? = nil
    ) {
        self.enabled = enabled
        self.placement = placement
        self.homeX = Self.clampFraction(homeX, fallback: 0.86)
        self.homeY = Self.clampFraction(homeY, fallback: 0.74)
        self.scale = min(
            max(scale.isFinite ? scale : 1, Self.scaleRange.lowerBound),
            Self.scaleRange.upperBound
        )
        self.frameRate = min(
            max(frameRate, Self.frameRateRange.lowerBound),
            Self.frameRateRange.upperBound
        )
        self.speechBubbles = speechBubbles
        self.deliversToPanel = deliversToPanel
        self.gestures = gestures
        self.chatZone = chatZone
        self.hostZone = hostZone
        self.sheet = sheet
    }

    public var clamped: Self {
        Self(
            enabled: enabled,
            placement: placement,
            homeX: homeX,
            homeY: homeY,
            scale: scale,
            frameRate: frameRate,
            speechBubbles: speechBubbles,
            deliversToPanel: deliversToPanel,
            gestures: gestures,
            chatZone: chatZone,
            hostZone: hostZone,
            sheet: sheet
        )
    }

    static func clampFraction(_ value: Double, fallback: Double) -> Double {
        min(max(value.isFinite ? value : fallback, 0), 1)
    }
}

/// Reads a user-selected sprite sheet from disk for the overlay server.
///
/// The server only ever serves a file the user explicitly picked, only if it
/// still has an image extension, and only up to a bounded size, so the overlay
/// endpoint cannot be turned into a general file reader.
public enum AvatarSheetLoader {
    public static let maximumBytes = 8 * 1_024 * 1_024

    public enum LoadError: Error, LocalizedError, Equatable {
        case unsupportedType(String)
        case tooLarge(Int)
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .unsupportedType(let ext):
                "\(ext.isEmpty ? "That file" : "." + ext) is not a supported sprite sheet. Use PNG, WebP, JPEG, or GIF."
            case .tooLarge(let bytes):
                "The sprite sheet is \(bytes / 1_024 / 1_024) MB. Keep it under 8 MB so OBS loads it quickly."
            case .unreadable(let path):
                "The sprite sheet at \(path) could not be read."
            }
        }
    }

    public static func contentType(forExtension fileExtension: String) -> String? {
        switch fileExtension.lowercased() {
        case "png": "image/png"
        case "webp": "image/webp"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        default: nil
        }
    }

    public static func load(path: String) throws -> (data: Data, contentType: String) {
        let url = URL(fileURLWithPath: path)
        guard let contentType = contentType(forExtension: url.pathExtension) else {
            throw LoadError.unsupportedType(url.pathExtension)
        }
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw LoadError.unreadable(url.lastPathComponent)
        }
        guard data.count <= maximumBytes else {
            throw LoadError.tooLarge(data.count)
        }
        return (data, contentType)
    }

    /// Optional `<sheet-name>.json` sidecar describing the grid and poses, so a
    /// sheet that is not laid out like the reference sheets still works:
    /// `{"columns":6,"rows":5,"poses":{"idle":[6],"walk":[12,13,14]}}`
    public static func describe(
        path: String,
        columns: Int? = nil,
        rows: Int? = nil,
        facing: AvatarSheetFacing? = nil,
        revision: Int = 1
    ) -> AvatarSheet {
        let sidecar = sidecar(for: path)
        return AvatarSheet(
            columns: columns ?? sidecar?.columns ?? 6,
            rows: rows ?? sidecar?.rows ?? 5,
            poses: sidecar?.poses,
            facing: facing ?? sidecar?.facing ?? .right,
            revision: revision
        )
    }

    private struct Sidecar: Decodable {
        let columns: Int?
        let rows: Int?
        let poses: [String: [Int]]?
        let facing: AvatarSheetFacing?
    }

    private static func sidecar(for path: String) -> Sidecar? {
        let url = URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("json")
        guard let data = FileManager.default.contents(atPath: url.path),
              data.count <= 64 * 1_024 else { return nil }
        return try? JSONDecoder().decode(Sidecar.self, from: data)
    }
}
