//
//  MIMEType.swift
//  PadReaderCore
//
//  MIME types for the files a content source serves to a web view.
//
//  A fixed table rather than `UTType`: the answer must not depend on which
//  types the host system happens to have registered, and several of these
//  (`spx`, `woff2`) have no system declaration on older OS versions.
//

import Foundation

public enum MIMEType {

    /// Served when the extension is unknown.
    public static let fallback = "application/octet-stream"

    /// MIME type for a file extension (without the dot, any case).
    public static func forPathExtension(_ pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "css":  return "text/css"
        case "js":   return "application/javascript"
        case "mjs":  return "text/javascript"
        case "html", "htm": return "text/html"
        case "xhtml": return "application/xhtml+xml"
        case "txt":  return "text/plain"
        case "png":  return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif":  return "image/gif"
        case "svg":  return "image/svg+xml"
        case "webp": return "image/webp"
        case "ico":  return "image/x-icon"
        case "bmp":  return "image/bmp"
        case "avif": return "image/avif"
        case "mp3":  return "audio/mpeg"
        case "wav":  return "audio/wav"
        case "ogg":  return "audio/ogg"
        case "spx":  return "audio/x-speex"
        case "opus": return "audio/ogg"
        case "m4a":  return "audio/mp4"
        case "aac":  return "audio/aac"
        case "mp4":  return "video/mp4"
        case "ttf":  return "font/ttf"
        case "otf":  return "font/otf"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "json": return "application/json"
        case "xml":  return "application/xml"
        default:     return fallback
        }
    }

    /// MIME type for a file name or path, by its extension.
    public static func forPath(_ path: String) -> String {
        forPathExtension((path as NSString).pathExtension)
    }

    /// Whether a response of this type should declare a text encoding.
    public static func isText(_ mimeType: String) -> Bool {
        mimeType.lowercased().hasPrefix("text/")
    }
}
