import Foundation
import Darwin
import PolyCore

/// A user-picked file has a session-only revision, intentionally separate
/// from the block stored in the document. Existing files need a matching read.
public struct ExternalTextFile: Sendable {
    public let url: URL
    public let body: String
    private let device: dev_t
    private let inode: ino_t

    private static func location(_ proposal: URL) throws -> URL {
        guard proposal.isFileURL, (proposal.host ?? "").isEmpty, !proposal.hasDirectoryPath,
              !proposal.lastPathComponent.hasPrefix("."),
              ["txt","py","md"].contains(proposal.pathExtension.lowercased()) else {
            throw PolyCoreError.invalidOperation("Choose a local .py, .txt or .md file.")
        }
        let parent = proposal.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        guard !parent.pathComponents.contains(where:{ $0.lowercased().hasSuffix(".macpoly") }),
              try parent.resourceValues(forKeys:[.volumeIsLocalKey]).volumeIsLocal == true else {
            throw PolyCoreError.invalidOperation("Choose a local folder outside native packages.")
        }
        return parent.appendingPathComponent(proposal.lastPathComponent,isDirectory:false)
    }

    public static func read(_ proposal: URL) throws -> Self {
        let url = try location(proposal)
        let fd = Darwin.open(url.path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw PolyCoreError.invalidOperation("Cannot open the selected file. Check permissions and links.") }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (0...Int64(TextBlock.maximumBytes)).contains(info.st_size) else {
            throw PolyCoreError.invalidOperation("Choose a regular file up to 256 KiB.")
        }
        let bytes = try handle.read(upToCount:TextBlock.maximumBytes+1) ?? Data()
        guard bytes.count == info.st_size, let body = String(data:bytes,encoding:.utf8), !bytes.contains(0) else {
            throw PolyCoreError.invalidOperation("Expected UTF-8 text without null characters.")
        }
        return Self(url:url,body:body,device:info.st_dev,inode:info.st_ino)
    }

    public static func create(_ body: String, at proposal: URL) throws -> Self {
        try publish(body,to:location(proposal),replacing:nil)
    }

    public func saving(_ body: String) throws -> Self {
        guard try Self.location(url) == url else { throw PolyCoreError.invalidOperation("The containing folder moved.") }
        return try Self.publish(body,to:url,replacing:self)
    }

    private static func publish(_ body: String, to url: URL, replacing expected: Self?) throws -> Self {
        try TextBlock.validate([.init(name:"Text",body:body)])
        let dir = Darwin.open(url.deletingLastPathComponent().path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { throw PolyCoreError.invalidOperation("The containing folder is inaccessible.") }
        defer { Darwin.close(dir) }
        guard flock(dir,LOCK_EX | LOCK_NB) == 0 else { throw PolyCoreError.invalidOperation("The folder is busy.") }
        let temp = ".text-" + UUID().uuidString
        let fd = openat(dir,temp,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,0o600)
        guard fd >= 0 else { throw PolyCoreError.invalidOperation("Could not write in the selected folder.") }
        defer { unlinkat(dir,temp,0) }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        try handle.write(contentsOf:Data(body.utf8))
        try handle.synchronize()
        try handle.close()
        if let expected {
            let current = try Self.read(url)
            guard current.url == expected.url, current.device == expected.device, current.inode == expected.inode,
                  current.body.utf8.elementsEqual(expected.body.utf8) else {
                throw PolyCoreError.invalidOperation("File changed since it was opened. Save a new copy or reopen it.")
            }
        }
        try Task.checkCancellation()
        guard renameatx_np(dir,temp,dir,url.lastPathComponent,expected == nil ? UInt32(RENAME_EXCL) : 0) == 0 else {
            throw PolyCoreError.invalidOperation("Cannot save file. For a new copy, choose an unused filename.")
        }
        return try read(url)
    }
}
