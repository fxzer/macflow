import Foundation

/// MacFlow 当前项目包格式，以及仍可读取的历史格式。
enum ProjectPackageFormat {
    static let fileExtension = "macflowproject"
    static let typeIdentifier = "cn.laogou.macflow-project"

    static var readableExtensions: [String] {
        [fileExtension] + LegacyProjectCompatibility.projectFileExtensions
    }

    static func recognizes(_ url: URL) -> Bool {
        readableExtensions.contains(url.pathExtension.lowercased())
    }
}

/// 集中保留旧版本标识，仅供偏好迁移和旧用户数据/项目读取使用。
enum LegacyProjectCompatibility {
    static let bundleIdentifier = "cn.laogou.dogsc"
    static let projectTypeIdentifier = "cn.laogou.dogsc-project"
    static let projectFileExtensions = ["dogscproject", "silkyproject"]

    private static let migrationMarker = "macflow.migration.legacy-preferences-v1"

    static var applicationSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var moviesDirectory: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    static var savedProjectsFolder: URL {
        moviesDirectory
            .appendingPathComponent("DogSC", isDirectory: true)
            .appendingPathComponent("项目", isDirectory: true)
    }

    static var workingProjectsFolder: URL {
        applicationSupportDirectory
            .appendingPathComponent("DogSC", isDirectory: true)
            .appendingPathComponent("未保存项目", isDirectory: true)
    }

    static var scenePresetAssetsFolder: URL {
        applicationSupportDirectory
            .appendingPathComponent("DogSC/ScenePresets/Assets", isDirectory: true)
    }

    static func migratePreferencesIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: migrationMarker) else { return }

        let oldPrefix = "\(bundleIdentifier)."
        let newPrefix = "cn.laogou.macflow."
        let oldValues = defaults.persistentDomain(forName: bundleIdentifier) ?? [:]
        var newValues = defaults.persistentDomain(forName: "cn.laogou.macflow") ?? [:]

        for (key, value) in oldValues {
            let newKey = key.hasPrefix(oldPrefix)
                ? newPrefix + String(key.dropFirst(oldPrefix.count))
                : key
            if newValues[newKey] == nil {
                newValues[newKey] = value
            }
        }

        if !newValues.isEmpty {
            defaults.setPersistentDomain(newValues, forName: "cn.laogou.macflow")
        }
        defaults.set(true, forKey: migrationMarker)
    }
}
