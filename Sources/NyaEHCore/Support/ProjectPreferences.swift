import Foundation
import OSLog

/// The operations used by AppPreferences, including the host's language domain.
protocol PreferenceStorage: AnyObject {
    func object(forKey key: String) -> Any?
    func string(forKey key: String) -> String?
    func data(forKey key: String) -> Data?
    func array(forKey key: String) -> [Any]?
    func bool(forKey key: String) -> Bool
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
    func persistentDomain(forName name: String) -> [String: Any]?
    func synchronize() -> Bool
}

extension UserDefaults: PreferenceStorage {}

/// One instance belongs to the import-test window scene, on the main actor.
final class ProjectPreferences: PreferenceStorage {
    private let file: URL
    private var values: [String: Any]
    private var dirty = false

    init(file: URL) throws {
        self.file = file
        guard file.standardizedFileURL.path == file.resolvingSymlinksInPath().path else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        do {
            let data = try Data(contentsOf: file)
            guard let decoded = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw CocoaError(.propertyListReadCorrupt)
            }
            values = decoded
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            values = [:]
            try write(values)
        }
    }

    func object(forKey key: String) -> Any? { values[key] }
    func string(forKey key: String) -> String? { values[key] as? String }
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func array(forKey key: String) -> [Any]? { values[key] as? [Any] }
    func bool(forKey key: String) -> Bool { (values[key] as? NSNumber)?.boolValue ?? false }
    func persistentDomain(forName name: String) -> [String: Any]? { values }

    func set(_ value: Any?, forKey key: String) {
        if !dirty, (values[key] as? NSObject)?.isEqual(value) == true { return }
        values[key] = value
        dirty = true
        _ = synchronize()
    }

    func removeObject(forKey key: String) { set(nil, forKey: key) }

    func synchronize() -> Bool {
        guard dirty else { return true }
        do {
            try write(values)
            dirty = false
            return true
        } catch {
            Logger().error("Could not save import-test preferences: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// A selected path and its bookmark must survive a failed write as a pair.
    func store(_ changes: [String: Any]) throws {
        let updated = values.merging(changes) { _, new in new }
        try write(updated)
        values = updated
        dirty = false
    }

    private func write(_ values: [String: Any]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        try data.write(to: file, options: .atomic)
    }
}
