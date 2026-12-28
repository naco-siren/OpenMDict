//
//  DictionaryManifest+FileCoding.swift
//  OpenMDictKit
//
//  The one definition of how a `DictManifest` becomes the bytes of
//  `<dict-id>/manifest.json` and back.
//
//  Why: the same file is written and read in several places — the local
//  save and load, the copy uploaded to iCloud, the manifest staged during a
//  download, the merged manifest written after an incremental update, and
//  the two readers of the iCloud copy. All of them have to agree: a device
//  reads what another device wrote, and the local reader reads what the
//  sync writer wrote. A place that configures its own encoder or decoder
//  by hand can drift from the others without anything failing. Keeping
//  the settings here, where a test target can reach them, means a change
//  to the format is one edit and turns `ManifestFileBytesTests` red.
//
//  The format, as written:
//    - JSON, pretty-printed (two-space indent, `"key" : value`), keys
//      sorted, `/` escaped as `\/`, no trailing newline.
//    - Dates as ISO 8601 in UTC at whole seconds
//      (`2023-11-14T22:13:20Z`). A fraction of a second is dropped on
//      write, towards the earlier second.
//  As read:
//    - Dates must be ISO 8601 strings with a time and a zone. Whether a
//      date that carries a fraction of a second is accepted is decided by
//      the Foundation the app runs on, not here: some versions refuse the
//      whole file, others read the fraction. This app never writes one.
//    - Which keys are required is decided by `DictManifest.init(from:)`,
//      not here.
//
//  Each call returns a new instance. `JSONEncoder` and `JSONDecoder` are
//  classes with mutable settings; handing out a shared one would let one
//  caller's change reach every other caller.
//

import Foundation

public extension DictManifest {

    /// A new encoder configured for `manifest.json`: ISO 8601 dates,
    /// pretty-printed, keys sorted.
    static func makeFileEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    /// A new decoder configured for `manifest.json`: ISO 8601 dates.
    static func makeFileDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
