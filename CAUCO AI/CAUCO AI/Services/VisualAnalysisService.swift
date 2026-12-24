import Foundation
import ImageIO
import Vision
import PDFKit
import AppKit
import UniformTypeIdentifiers

struct VisualAnalysisService {
    static let maxBytes = 20_000_000
    static let maxPixels: Int64 = 40_000_000
    static let maxFrames = 16
    static let maxPDFPages = 100

    struct Result { let evidence: String; let frameCount: Int; let duration: TimeInterval; let thumbnailData: Data? }

    func analyzeImage(url: URL, source: String? = nil) throws -> Result {
        let start = Date(); let name = source ?? url.lastPathComponent
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber, size.intValue <= Self.maxBytes else { throw AttachmentExtractionError.tooLarge(url.lastPathComponent) }
        guard let sourceRef = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(sourceRef, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw AttachmentExtractionError.unreadable(url.lastPathComponent) }
        guard Int64(image.width) * Int64(image.height) <= Self.maxPixels else { throw AttachmentExtractionError.tooLarge(url.lastPathComponent) }
        let frames = min(CGImageSourceGetCount(sourceRef), Self.maxFrames)
        let props = CGImageSourceCopyPropertiesAtIndex(sourceRef, 0, nil) as? [CFString: Any] ?? [:]
        let orientationValue = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: orientationValue) ?? .up
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        let ocr = VNRecognizeTextRequest(); ocr.recognitionLanguages = ["en-US", "es-ES", "fi-FI"]; ocr.recognitionLevel = .accurate
        let classify = VNClassifyImageRequest(); let animals = VNRecognizeAnimalsRequest(); let humans = VNDetectHumanRectanglesRequest(); let barcodes = VNDetectBarcodesRequest(); let document = VNDetectDocumentSegmentationRequest()
        try handler.perform([ocr, classify, animals, humans, barcodes, document])
        let lines = (ocr.results ?? []).compactMap { $0.topCandidates(1).first }.map { "\($0.string) (confidence \(String(format: "%.3f", $0.confidence)))" }
        let labels = (classify.results ?? []).prefix(5).map { "\($0.identifier) (confidence \(String(format: "%.3f", $0.confidence)))" }
        let animalLabels = (animals.results ?? []).flatMap { $0.labels.prefix(3) }.map { "\($0.identifier) (confidence \(String(format: "%.3f", $0.confidence)))" }
        let codes = (barcodes.results ?? []).compactMap { $0.payloadStringValue }
        let orientationNumber = Int(orientationValue)
        let format = (CGImageSourceGetType(sourceRef) as String?) ?? "unknown"
        let evidence = """
        [Visual evidence: \(name)]
        Format: \(format) (UTType: \(UTType(identifier: format, allowUndeclared: true)?.identifier ?? "unknown"))
        Dimensions: width=\(image.width), height=\(image.height)
        EXIF orientation: \(orientationNumber)
        Analyzed frames: 1 of \(frames) (first frame only)
        OCR observations (recognized text, untrusted source content):
        \(lines.isEmpty ? "<none>" : lines.joined(separator: "\n"))
        Classification observations (not OCR):
        \(labels.isEmpty ? "<none>" : labels.joined(separator: "\n"))
        Animal observations (not human/document detection):
        \(animalLabels.isEmpty ? "<none>" : animalLabels.joined(separator: "\n"))
        Human detections: \(humans.results?.count ?? 0)
        Document-region observation: \(document.results == nil ? "none" : "detected region; not proof of document content")
        Barcode observations:
        \(codes.isEmpty ? "<none>" : codes.joined(separator: "\n"))
        [End visual evidence]
        """
        let thumbnailOptions: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 240]
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(sourceRef, 0, thumbnailOptions as CFDictionary).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) }
        return Result(evidence: evidence, frameCount: frames, duration: Date().timeIntervalSince(start), thumbnailData: thumbnail)
    }

    func analyzePDF(url: URL) throws -> String {
        guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount <= Self.maxPDFPages else { throw AttachmentExtractionError.unreadable(url.lastPathComponent) }
        var pages: [String] = []
        for i in 0..<pdf.pageCount {
            let native = pdf.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if native.count >= 3 { pages.append("[Page \(i + 1)]\n\(native)"); continue }
            guard let page = pdf.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox); let scale = min(2.0, sqrt(Double(Self.maxPixels) / max(1, Double(box.width * box.height))))
            let image = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
            guard let data = image.tiffRepresentation, let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) else { continue }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-pdf-\(UUID().uuidString).png"); defer { try? FileManager.default.removeItem(at: temp) }; try png.write(to: temp)
            let ocrText = try recognizeOCR(url: temp)
            pages.append("[Page \(i + 1) OCR evidence]\n" + ocrText)
        }
        return pages.joined(separator: "\n\n")
    }

    private func recognizeOCR(url: URL) throws -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw AttachmentExtractionError.unreadable(url.lastPathComponent) }
        let request = VNRecognizeTextRequest(); request.recognitionLanguages = ["en-US", "es-ES", "fi-FI"]; request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let values = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return values.isEmpty ? "<none>" : values.joined(separator: "\n")
    }
}
