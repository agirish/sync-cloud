import AppKit
import CoreText
import Foundation
import Sync
import Testing
import Vision
@testable import SyncCloud

/// VD9: the reader marks a foil number printed in red on a US visa foil, and nothing else. Every
/// number is made up.
@Suite(.machinePinned(.textRecognition)) struct VaultRedInkTests {
    /// A page of `lines`, each in its color: Vision reads the pixels, as it reads a scan.
    static func page(_ lines: [(String, CGColor)], width: Int = 1700, height: Int = 1100) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let size = CGFloat(width) / 30
        for (i, (line, color)) in lines.enumerated() {
            let attributed = NSAttributedString(string: line, attributes: [
                .font: NSFont.boldSystemFont(ofSize: size), .foregroundColor: NSColor(cgColor: color) ?? .black])
            context.textPosition = CGPoint(x: size, y: CGFloat(height) - size * 2.2 * CGFloat(i + 1))
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        return try #require(context.makeImage())
    }

    static let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    static let red = CGColor(red: 0.8, green: 0.05, blue: 0.1, alpha: 1)

    @Test func aFoilNumberInRedIsMarkedAndOneInBlackIsNot() throws {
        let image = try Self.page([("UNITED STATES OF AMERICA VISA", Self.black),
                                   ("Control Number 20241234560001", Self.black),
                                   ("Passport Number", Self.black), ("L8988901", Self.black),
                                   ("K9876543", Self.red)])
        let lines = try VaultFolderReader.read(image, on: .cpu)
        #expect(lines.contains(VaultReading.redInkLine("K9876543")), "\(lines)")
        #expect(!lines.contains { $0.hasPrefix(VaultReading.redInkMark) && $0.contains("L8988901") })
        // The marker follows its own line.
        if let at = lines.firstIndex(of: VaultReading.redInkLine("K9876543")) {
            #expect(at > 0 && lines[at - 1].contains("9876543"))
        }
    }

    @Test func noMarkOffAVisaFoil() throws {
        // A pharmacy card's Processor Control Number, its member number in red: no visa.
        let card = try Self.page([("Processor Control Number ADV", Self.black), ("K9876543", Self.red)])
        #expect(!(try VaultFolderReader.read(card, on: .cpu)).contains { $0.hasPrefix(VaultReading.redInkMark) })
        // A foil whose number is black (a black-and-white copy).
        let copy = try Self.page([("VISA", Self.black), ("Control Number 20241234560001", Self.black), ("K9876543", Self.black)])
        #expect(!(try VaultFolderReader.read(copy, on: .cpu)).contains { $0.hasPrefix(VaultReading.redInkMark) })
    }
}

/// The ink weighing alone, on drawn boxes, without Vision: what GitHub's machines can run.
@Suite struct VaultRedInkPixelTests {
    /// A white page with each box (Vision's, from the bottom left, 0 to 1) filled in its color.
    static func page(_ boxes: [(CGRect, CGColor)], width: Int = 400, height: Int = 300) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (box, color) in boxes {
            context.setFillColor(color)
            context.fill(CGRect(x: box.minX * CGFloat(width), y: box.minY * CGFloat(height),
                                width: box.width * CGFloat(width), height: box.height * CGFloat(height)))
        }
        return try #require(context.makeImage())
    }

    static let top = CGRect(x: 0.1, y: 0.7, width: 0.5, height: 0.1)
    static let middle = CGRect(x: 0.1, y: 0.45, width: 0.5, height: 0.1)
    static let bottom = CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.1)
    static let blank = CGRect(x: 0.8, y: 0.8, width: 0.1, height: 0.1)

    static func foil(redAt red: CGRect, header: String = "VISA") -> [(line: String, box: CGRect)] {
        [(header, blank), ("Control Number 20241234560001", blank), ("L8988901", middle), ("K9876543", red)]
    }

    @Test func onlyTheNumberInRedIsMarked() throws {
        let image = try Self.page([(Self.bottom, VaultRedInkTests.red), (Self.middle, VaultRedInkTests.black)])
        let lines = VaultFolderReader.redInkMarked(Self.foil(redAt: Self.bottom), in: image)
        #expect(lines == ["VISA", "Control Number 20241234560001", "L8988901", "K9876543", VaultReading.redInkLine("K9876543")])
    }

    @Test func aBoxIsMeasuredFromTheBottomLeft() throws {
        // Red at the top of the page; the observation's box, from the bottom left, is at the bottom.
        let image = try Self.page([(Self.top, VaultRedInkTests.red), (Self.middle, VaultRedInkTests.black)])
        let lines = VaultFolderReader.redInkMarked(Self.foil(redAt: Self.bottom), in: image)
        #expect(!lines.contains { $0.hasPrefix(VaultReading.redInkMark) }, "\(lines)")
        #expect(VaultFolderReader.redShare(of: image, in: Self.top) > 0.9)
    }

    @Test func nothingIsMarkedOffAVisaPage() throws {
        let image = try Self.page([(Self.bottom, VaultRedInkTests.red)])
        let card = VaultFolderReader.redInkMarked(Self.foil(redAt: Self.bottom, header: "Pharmacy card"), in: image)
        #expect(card == ["Pharmacy card", "Control Number 20241234560001", "L8988901", "K9876543"])
    }
}
