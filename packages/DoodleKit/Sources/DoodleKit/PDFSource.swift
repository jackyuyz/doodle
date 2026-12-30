import CoreGraphics
import CryptoKit
import Foundation

/// One immutable original per digest within a library. Page numbers are one-based
/// Core Graphics source indices, independent of the catalog's mutable sort rank.
public struct PDFBackground: Hashable, Sendable {
    public let source: PDFSource
    public let number: Int

    public static let surface = CGRect(x: 0, y: 0, width: Page.size.width, height: Page.size.height - Page.textHeight)

    /// Region uses top-left writing coordinates. Only tiles can exceed 3x.
    public func render(in folder: URL, scale: CGFloat = 2, region: CGRect = surface) throws -> CGImage {
        guard (0.125...6).contains(scale), !region.isEmpty, Self.surface.contains(region),
              region.width * region.height * scale * scale <= Self.surface.width * Self.surface.height * 9
        else { throw PDFSource.Problem.invalid }
        let width = Int(ceil(region.width * scale))
        let height = Int(ceil(region.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw PDFSource.Problem.render
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -region.minX, y: region.maxY - Self.surface.height)
        try draw(in: folder, context: context)
        guard let image = context.makeImage() else { throw PDFSource.Problem.render }
        return image
    }

    /// Draw directly into a bottom-left PDF context, preserving vector paths.
    public func draw(in folder: URL, context: CGContext) throws {
        guard let doc = CGPDFDocument(source.url(in: folder) as CFURL), let pdf = doc.page(at: number),
              doc.numberOfPages == source.pageCount else { throw PDFSource.Problem.invalid }
        let rect = Self.surface
        context.saveGState()
        defer { context.restoreGState() }
        // Core Graphics can leave a small source at its native size in a
        // larger destination. Map the rotated crop to points first, then
        // apply our own fit so raster resolution never changes ink alignment.
        let crop = pdf.getBoxRect(.cropBox).intersection(pdf.getBoxRect(.mediaBox))
        guard !crop.isEmpty, !crop.isInfinite else { throw PDFSource.Problem.invalid }
        let turned = pdf.rotationAngle % 180 != 0
        let bounds = CGRect(x: 0, y: 0, width: turned ? crop.height : crop.width,
                            height: turned ? crop.width : crop.height)
        let fit = min(rect.width / bounds.width, rect.height / bounds.height)
        guard fit.isFinite, fit > 0 else { throw PDFSource.Problem.invalid }
        context.translateBy(x: rect.midX - bounds.midX * fit, y: rect.midY - bounds.midY * fit)
        context.scaleBy(x: fit, y: fit)
        context.concatenate(pdf.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
        context.clip(to: crop)
        context.drawPDFPage(pdf)
    }
}

public struct PDFSource: Hashable, Sendable {
    public enum Problem: LocalizedError {
        case invalid, locked, limit, render, damaged
        public var errorDescription: String? {
            switch self {
            case .invalid: "Choose a readable PDF with at least one page."
            case .locked: "This PDF is encrypted. Choose an unlocked copy."
            case .limit: "Choose a PDF up to 256 MB and 2,000 pages."
            case .render: "Couldn’t display this PDF page."
            case .damaged: "The PDF copy could not be verified. Try downloading it again."
            }
        }
    }

    public let digest: String
    public let byteCount: Int
    public let pageCount: Int
    private static let maximumBytes = 256 * 1024 * 1024
    private static let maximumPages = 2_000
    var descriptor: String { "\(digest):\(byteCount):\(pageCount)" }

    init(descriptor: String) throws {
        let parts = descriptor.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].utf8.count == 64,
              parts[0].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let bytes = Int(parts[1]), (1...Self.maximumBytes).contains(bytes),
              let pages = Int(parts[2]), (1...Self.maximumPages).contains(pages) else {
            throw Library.Problem.invalid
        }
        digest = String(parts[0])
        byteCount = bytes
        pageCount = pages
    }

    public func url(in folder: URL) -> URL { folder.appending(path: "\(digest).pdf") }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func verify(_ file: URL) throws {
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == byteCount,
              try Self.hash(Data(contentsOf: file, options: .mappedIfSafe)) == digest else { throw Problem.damaged }
    }

    public static func store(_ file: URL, in folder: URL) throws -> Self {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { throw Problem.invalid }
        guard size <= maximumBytes else { throw Problem.limit }
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        guard bytes.count == size, let provider = CGDataProvider(data: bytes as CFData),
              let doc = CGPDFDocument(provider) else { throw Problem.invalid }
        guard !doc.isEncrypted else { throw Problem.locked }
        let count = doc.numberOfPages
        guard count > 0 else { throw Problem.invalid }
        guard count <= maximumPages else { throw Problem.limit }
        for number in 1...count {
            try Task.checkCancellation()
            guard let page = doc.page(at: number), !page.getBoxRect(.cropBox).isEmpty else { throw Problem.invalid }
        }
        let source = try Self(descriptor: "\(hash(bytes)):\(size):\(count)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = source.url(in: folder)
        if (try? source.verify(destination)) == nil {
            try bytes.write(to: destination, options: .atomic)
            try source.verify(destination)
        }
        return source
    }
}
