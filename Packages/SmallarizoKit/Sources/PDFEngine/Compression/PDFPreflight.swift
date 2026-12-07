import CoreEngine
import Foundation
import PDFKit

public struct PDFPreflight: Sendable {
    public let pageCount: Int
    public let isEncrypted: Bool
    public let isSigned: Bool
    public let isPDFA: Bool
    public let hasForm: Bool
    public let text: String

    public static func inspect(_ url: URL, password: String?) throws -> PDFPreflight {
        guard let document = PDFDocument(url: url) else { throw CompressionError.unreadable }
        if document.isLocked {
            guard let password, !password.isEmpty else { throw CompressionError.passwordRequired }
            guard document.unlock(withPassword: password) else { throw CompressionError.wrongPassword }
        }
        let raw = (try? Data(contentsOf: url, options: .mappedIfSafe)) ?? Data()
        var hasForm = false
        for index in 0..<document.pageCount {
            if document.page(at: index)?.annotations.contains(where: { $0.widgetFieldType != .init(rawValue: "") && $0.type == "Widget" })
                == true
            {
                hasForm = true
                break
            }
        }
        return PDFPreflight(
            pageCount: document.pageCount,
            isEncrypted: document.isEncrypted,
            isSigned: containsSignature(raw),
            isPDFA: raw.range(of: Data("pdfaid:part".utf8)) != nil,
            hasForm: hasForm,
            text: document.string ?? ""
        )
    }

    static func containsSignature(_ data: Data) -> Bool {
        guard data.range(of: Data("/ByteRange".utf8)) != nil else { return false }
        return data.range(of: Data("/Sig".utf8)) != nil
    }
}
