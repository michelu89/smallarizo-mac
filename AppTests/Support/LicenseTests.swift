import Foundation
import Testing

@testable import Smallarizo

@Suite("Open-source licences")
struct LicenseTests {
    private func entries() throws -> [String: LicenseEntry] {
        let url = try #require(Bundle.main.url(forResource: "ThirdPartyLicenses", withExtension: "json"))
        let list = try JSONDecoder().decode([LicenseEntry].self, from: Data(contentsOf: url))
        return Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0) })
    }

    @Test("Every component has a licence text with a copyright line; no copyleft licence")
    func complete() throws {
        let all = try entries()
        for name in ["libwebp", "oxipng", "qpdf", "libjpeg-turbo"] { #expect(all[name] != nil, "\(name)") }
        for entry in all.values {
            #expect(!entry.copyright.isEmpty, "\(entry.name)")
            #expect(entry.sections.contains { $0.kind == "license" }, "\(entry.name)")
            for section in entry.sections { #expect(!section.text.hasPrefix("---"), "\(entry.name)") }
            for copyleft in ["GPL", "MPL"] { #expect(!entry.license.contains(copyleft), "\(entry.name)") }
        }
    }

    @Test("Required notices: IJG sentence, zlib text, qpdf NOTICE, libwebp PATENTS, libdeflate MIT")
    func notices() throws {
        let all = try entries()
        let jpegEntry = try #require(all["libjpeg-turbo"])
        let jpeg = jpegEntry.fullText
        #expect(jpegEntry.sections.first?.text == "This software is based in part on the work of the Independent JPEG Group.")
        #expect(jpegEntry.sections.contains { $0.detail == "IJG" } && jpegEntry.sections.contains { $0.detail == "Zlib" })
        #expect(jpeg.contains("This software is provided 'as-is'"))
        #expect(jpeg.contains("Redistributions of source code must retain"))
        #expect(try #require(all["qpdf"]).sections.contains { $0.kind == "notice" })
        #expect(try #require(all["libwebp"]).sections.contains { $0.kind == "patents" })
        let deflateEntry = try #require(all["libdeflate-sys (Rust)"])
        #expect(deflateEntry.sections.contains { $0.kind == "bundled" && $0.detail == "libdeflate" })
        let deflate = deflateEntry.fullText
        #expect(deflate.contains("Copyright 2016 Eric Biggers") && deflate.contains("Permission is hereby granted"))
    }

    @Test("Smallarizo itself is listed first under GPL-3.0 with the full licence text")
    @MainActor
    func ownLicense() throws {
        let own = try #require(LicenseEntry.own())
        #expect(own.license == "GPL-3.0" && own.copyright == ["Copyright © 2026 michelu89"])
        #expect(own.fullText.contains("GNU GENERAL PUBLIC LICENSE") && own.fullText.contains("Version 3, 29 June 2007"))
        #expect(LicensesView.entries.first?.name == "Smallarizo")
    }

    @Test("Every bundled licence is compatible with GPL-3.0")
    func compatibleWithGPL() throws {
        let compatible: Set<String> = ["MIT", "Apache-2.0", "BSD-3-Clause", "Zlib", "IJG"]
        for entry in try entries().values {
            let terms = entry.license.components(separatedBy: " ").filter { !["AND", "OR"].contains($0) }
            let options = entry.license.contains(" OR ") ? terms.filter(compatible.contains) : terms
            #expect(!options.isEmpty && options.allSatisfy(compatible.contains), "\(entry.name): \(entry.license)")
        }
    }
}
