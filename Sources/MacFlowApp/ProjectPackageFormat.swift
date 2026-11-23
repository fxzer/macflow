import Foundation

/// The only project package format MacFlow reads and writes.
enum ProjectPackageFormat {
    static let fileExtension = "macflowproject"
    static let typeIdentifier = "cn.laogou.macflow-project"

    static func recognizes(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == fileExtension
    }
}
