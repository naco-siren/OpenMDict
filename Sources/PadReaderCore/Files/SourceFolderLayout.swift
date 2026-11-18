//
//  SourceFolderLayout.swift
//  PadReaderCore
//
//  Says where the files of an installed content source live on disk:
//
//      <root>/<id>/                          one folder per source
//      <root>/<id>/<manifest file name>      what the folder contains
//      <root>/<id>/<main file name>          the source's main file
//      <root>/<id>/<resource folder name>/   one folder per kind of resource
//      <root>/<staging folder name>/<id>/    a source still being fetched
//
//  Why this is a type of its own. The same paths are needed by the service
//  that imports and removes sources, by the one that fetches them from the
//  cloud, and by an app extension that reads them without loading either
//  service. Each of them spelling the paths out again is how two of them
//  come to disagree about where a file is.
//
//  Why every function says "folder" or "file" the way it does. Folder URLs
//  are built with `appendingPathComponent(_:isDirectory: true)`: the result
//  always ends in a slash and the disk is never consulted. File URLs are
//  built with `appendingPathComponent(_:)`, which has no such flag. That
//  form looks at the disk: when a folder already exists at the resulting
//  path the URL ends in a slash, otherwise it does not (unless the name
//  itself ends in a slash, or is `.` or `..`). So the URL of a file that is
//  really a file never ends in a slash, and the two forms can give
//  different `absoluteString` values for one and the same path. URLs are
//  compared and used as keys by their string, so each function keeps
//  exactly the form the calling code has always used, and the tests compare
//  every function with the original code both with and without an item on
//  disk.
//
//  Nothing here creates, checks or removes anything; the functions only
//  build URLs. Ids and names are used as given: a slash in one adds further
//  path levels, `..` is kept as written, and an empty name is not rejected.
//  Callers pass ids and names they already trust.
//

import Foundation

public struct SourceFolderLayout: Sendable {

    /// The folder that holds one folder per installed source.
    public let root: URL

    /// Name of the file, directly inside a source's folder, that lists what
    /// the folder contains.
    public let manifestFileName: String

    /// Name of the folder, directly inside `root`, under which sources are
    /// assembled while they are being fetched.
    public let stagingFolderName: String

    /// - Parameters:
    ///   - root: The folder that holds one folder per installed source. It
    ///     is used as given; build it with `isDirectory: true` so that it
    ///     ends in a slash.
    ///   - manifestFileName: Name of the manifest file inside each source's
    ///     folder.
    ///   - stagingFolderName: Name of the staging folder inside `root`. Give
    ///     it a leading dot when a scan of `root` for installed sources
    ///     skips hidden names, so that the staging folder is not taken for
    ///     a source.
    public init(root: URL, manifestFileName: String, stagingFolderName: String) {
        self.root = root
        self.manifestFileName = manifestFileName
        self.stagingFolderName = stagingFolderName
    }

    // MARK: - An installed source

    /// The folder of the source with the given id:
    /// `root.appendingPathComponent(id, isDirectory: true)`.
    public func folder(for id: String) -> URL {
        root.appendingPathComponent(id, isDirectory: true)
    }

    /// The manifest file of the source with the given id:
    /// `folder(for: id).appendingPathComponent(manifestFileName)`.
    public func manifestFile(for id: String) -> URL {
        folder(for: id).appendingPathComponent(manifestFileName)
    }

    /// A file directly inside the source's folder, normally its main file:
    /// `folder(for: id).appendingPathComponent(fileName)`.
    ///
    /// - Parameters:
    ///   - id: The source's id.
    ///   - fileName: The file's name, as recorded in the manifest.
    public func mainFile(for id: String, fileName: String) -> URL {
        folder(for: id).appendingPathComponent(fileName)
    }

    /// One of the resource folders inside the source's folder:
    /// `folder(for: id).appendingPathComponent(name, isDirectory: true)`.
    ///
    /// - Parameters:
    ///   - id: The source's id.
    ///   - name: The resource folder's name, e.g. `"css"`.
    public func resourceFolder(for id: String, named name: String) -> URL {
        folder(for: id).appendingPathComponent(name, isDirectory: true)
    }

    // MARK: - A source being fetched

    /// The folder under which sources are assembled while they are being
    /// fetched: `root.appendingPathComponent(stagingFolderName, isDirectory: true)`.
    public var stagingRoot: URL {
        root.appendingPathComponent(stagingFolderName, isDirectory: true)
    }

    /// The folder in which the source with the given id is assembled while
    /// it is being fetched:
    /// `stagingRoot.appendingPathComponent(id, isDirectory: true)`.
    ///
    /// A source is moved from here to `folder(for:)` only once all of it is
    /// present, so a folder at `folder(for:)` never holds half a fetch.
    public func stagingFolder(for id: String) -> URL {
        stagingRoot.appendingPathComponent(id, isDirectory: true)
    }
}
