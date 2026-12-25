import GRDB

struct ImageProcessorModel {
    var id: String
    var type: String
    var order: Int
    var isEnabled: Bool
    var configuration: Configuration

    static func createTable(_ db: Database) throws {
        try db.create(table: databaseTableName, ifNotExists: true) {
            $0.primaryKey("id", .text)
            $0.column("type", .text).notNull()
            $0.column("order", .integer).notNull()
            $0.column("isEnabled", .boolean).notNull()
            $0.column("configuration", .text).notNull()
        }
    }
}

extension ImageProcessorModel: TableRecord { static let databaseTableName = "imageprocessor" }

extension ImageProcessorModel: Codable, FetchableRecord, PersistableRecord {}

extension ImageProcessorModel {
    struct Configuration: Codable {
        var downsample: Downsample?
        var monochromeTone: MonochromeTone?
        var scanCleanup: ScanCleanup?
        var paperTint: PaperTint?
        var remote: Remote?
        var coreML: CoreML?

        struct Downsample: Codable { var aggressiveness: Double }

        struct MonochromeTone: Codable {
            var color: String?
            var intensity: Double
        }

        struct ScanCleanup: Codable {
            var blackPoint: Double
            var whitePoint: Double
        }

        struct PaperTint: Codable {
            var color: String
            var intensity: Double
        }

        struct Remote: Codable {
            var serverURL: String
            var metadata: RemoteMetadata
            var configValues: [ConfigValue]
            var username: String?
            var password: String?
            var authTokens: JWTAuthSession.Tokens?
        }

        struct CoreML: Codable {
            var metadata: CoreMLModelMetadata
            var threshold: Double?
        }
    }
}
