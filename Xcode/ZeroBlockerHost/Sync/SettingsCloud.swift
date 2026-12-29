import CloudKit

struct CloudCopy: Equatable, Sendable {
    var data: Data
    var tag: Data
}

enum CloudError: Error, Equatable {
    case noAccount
    case restricted
    case temporarilyUnavailable
    case offline
    case busy(TimeInterval)
    case conflict
    case storageFull
    case tooLarge
    case deletedByUser
    case notEntitled
    case other(String)
}

protocol SettingsCloud: Sendable {
    func account() async throws -> String
    func prepare() async throws
    func fetch() async throws -> CloudCopy?
    func save(_ data: Data, replacing copy: CloudCopy?) async throws
}

struct CloudKitSettings: SettingsCloud {
    private static let zoneID = CKRecordZone.ID(zoneName: "Settings")
    private static let recordID = CKRecord.ID(recordName: "preferences", zoneID: zoneID)
    private static let recordType = "Preferences"
    private static let field = "payload"

    private let container: CKContainer
    private var database: CKDatabase { container.privateCloudDatabase }

    init?() {
        guard let identifier = CloudAccess.containerIdentifier() else { return nil }
        container = CKContainer(identifier: identifier)
    }

    func account() async throws -> String {
        try await mapped {
            switch try await container.accountStatus() {
            case .available: return try await container.userRecordID().recordName
            case .noAccount: throw CloudError.noAccount
            case .restricted: throw CloudError.restricted
            case .temporarilyUnavailable: throw CloudError.temporarilyUnavailable
            case .couldNotDetermine: throw CloudError.offline
            @unknown default: throw CloudError.temporarilyUnavailable
            }
        }
    }

    func prepare() async throws {
        try await mapped { _ = try await database.save(CKRecordZone(zoneID: Self.zoneID)) }
    }

    func fetch() async throws -> CloudCopy? {
        try await mapped {
            do {
                let record = try await database.record(for: Self.recordID)
                let data = record.encryptedValues[Self.field] as? Data ?? Data()
                return CloudCopy(data: data, tag: Self.tag(of: record))
            } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
                return nil
            }
        }
    }

    func save(_ data: Data, replacing copy: CloudCopy?) async throws {
        try await mapped {
            do {
                try await write(data, to: Self.record(replacing: copy))
            } catch let error as CKError where error.code == .zoneNotFound {
                if error.userInfo[CKErrorUserDidResetEncryptedDataKey] != nil {
                    _ = try await database.deleteRecordZone(withID: Self.zoneID)
                }
                _ = try await database.save(CKRecordZone(zoneID: Self.zoneID))
                try await write(data, to: Self.record(replacing: nil))
            }
        }
    }

    private func write(_ data: Data, to record: CKRecord) async throws {
        record.encryptedValues[Self.field] = data
        let result = try await database.modifyRecords(
            saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true
        )
        for outcome in result.saveResults.values { _ = try outcome.get() }
    }

    private static func record(replacing copy: CloudCopy?) -> CKRecord {
        if let copy, let decoder = try? NSKeyedUnarchiver(forReadingFrom: copy.tag) {
            decoder.requiresSecureCoding = true
            defer { decoder.finishDecoding() }
            if let record = CKRecord(coder: decoder) { return record }
        }
        return CKRecord(recordType: recordType, recordID: recordID)
    }

    private static func tag(of record: CKRecord) -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        archiver.finishEncoding()
        return archiver.encodedData
    }

    private func mapped<Value: Sendable>(_ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch let error as CKError {
            throw CloudError(error)
        }
    }
}

extension CloudError {
    init(_ error: CKError) {
        switch error.code {
        case .networkUnavailable, .networkFailure: self = .offline
        case .notAuthenticated: self = .noAccount
        case .managedAccountRestricted: self = .restricted
        case .accountTemporarilyUnavailable: self = .temporarilyUnavailable
        case .serviceUnavailable, .requestRateLimited, .zoneBusy: self = .busy(error.retryAfterSeconds ?? 60)
        case .serverRecordChanged: self = .conflict
        case .quotaExceeded: self = .storageFull
        case .limitExceeded: self = .tooLarge
        case .userDeletedZone: self = .deletedByUser
        case .missingEntitlement, .badContainer: self = .notEntitled
        case .partialFailure:
            let causes = (error.partialErrorsByItemID ?? [:]).values.compactMap { $0 as? CKError }
            let cause = causes.first { $0.code != .batchRequestFailed && $0.code != .partialFailure }
            self = cause.map(CloudError.init) ?? .other(error.localizedDescription)
        default: self = .other(error.localizedDescription)
        }
    }
}
