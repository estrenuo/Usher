import AppKit
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import UsherKit

@Suite struct FileTextTests {
    /// Black text on white, as a screenshot or scanner makes it.
    private func picture(_ text: String, width: Int = 1_200, height: Int = 400) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let words = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black])
        context.textPosition = CGPoint(x: 60, y: height / 2)
        CTLineDraw(CTLineCreateWithAttributedString(words), context)
        return try #require(context.makeImage())
    }

    private func write(_ image: CGImage, to url: URL, turned orientation: CGImagePropertyOrientation = .up) throws {
        let type: UTType = url.pathExtension == "png" ? .png : .jpeg
        let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        #expect(CGImageDestinationFinalize(file))
    }

    /// A PDF with only pictures on its pages.
    private func scan(_ pages: [CGImage], to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 600, height: 200)
        let pdf = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for page in pages {
            pdf.beginPDFPage(nil)
            pdf.draw(page, in: box)
            pdf.endPDFPage()
        }
        pdf.closePDF()
    }

    @Test func textInAPictureIsFound() throws {
        let scratch = try Scratch(), file = scratch.url.appending(path: "Screenshot.png")
        try write(picture("Invoice 4711 from Northwind"), to: file)
        #expect(FileText.read(file)?.contains("Invoice 4711") == true)
        #expect(try #require(FileFacts(at: file)).contents()?.contains("Northwind") == true)
    }

    @Test func aPhotoOnItsSideIsTurnedFirst() throws {
        let scratch = try Scratch(), file = scratch.url.appending(path: "photo.jpg")
        let upright = try picture("Invoice 4711"), size = CGSize(width: upright.height, height: upright.width)
        let context = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // A quarter turn to the left, with the note a camera adds to turn it back.
        context.translateBy(x: size.width, y: 0)
        context.rotate(by: .pi / 2)
        context.draw(upright, in: CGRect(x: 0, y: 0, width: upright.width, height: upright.height))
        try write(#require(context.makeImage()), to: file, turned: .right)
        #expect(FileText.read(file)?.contains("Invoice 4711") == true)
    }

    @Test func textInAScannedPDFIsFound() throws {
        let scratch = try Scratch(), file = scratch.url.appending(path: "scan.pdf")
        try scan([picture("First page"), picture("Invoice 4711 from Northwind")], to: file)
        #expect(PDFDocument(url: file)?.string?.contains("Invoice") != true, "the PDF has no text of its own")
        #expect(FileText.read(file)?.contains("Invoice 4711") == true)
    }

    @Test func aPictureWithoutTextIsReadAndEmpty() throws {
        let scratch = try Scratch()
        for (name, width) in [("blank.png", 800), ("dot.png", 8)] {
            let file = scratch.url.appending(path: name)
            try write(picture("", width: width, height: width), to: file)
            #expect(FileText.read(file) == "")
        }
        // Not a picture at all, whatever its name says.
        #expect(FileText.read(try scratch.file("broken.jpg")) == "")
    }

    @Test func onlyTheFirstPagesOfALongScanAreRead() throws {
        let scratch = try Scratch(), file = scratch.url.appending(path: "book.pdf")
        let blank = try picture("")
        try scan(Array(repeating: blank, count: FileText.mostScannedPages) + [picture("Last page")], to: file)
        #expect(FileText.read(file)?.contains("Last") == false)
    }

    @Test func aRuleSortsAScreenshotByItsText() async throws {
        let scratch = try Scratch(), folder = try scratch.folder("in"), out = try scratch.folder("out")
        try write(picture("Boarding pass to Lisbon"), to: folder.appending(path: "Screenshot 1.png"))
        try write(picture("Shopping list"), to: folder.appending(path: "Screenshot 2.png"))
        let rule = Rule(name: "Travel", isOn: true, conditions: [Condition(.contents, .contains, text: "boarding pass")],
                        actions: [Action(.move, folder: out.path)], activeSince: .distantPast)
        try await Sorter().sortSettled(FolderPlan(id: UUID(), url: folder, rules: [rule]), Log())
        #expect(scratch.exists("out/Screenshot 1.png") && scratch.exists("in/Screenshot 2.png"))
    }
}
