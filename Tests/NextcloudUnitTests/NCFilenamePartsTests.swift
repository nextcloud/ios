// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import Nextcloud

@Suite("NCFilenameParts")
struct NCFilenamePartsTests {

    @Test("Splits on the last dot")
    func split() {
        let parts = NCFilenameParts("archive.tar.gz", isDirectory: false)

        #expect(parts.title == "archive.tar")
        #expect(parts.fileExtension == ".gz")
        #expect(parts.displayName == "archive.tar.gz")
    }

    @Test("Keeps names whole when there is nothing to split", arguments: [
        ("My Folder.backup", true),
        ("Makefile", false),
        (".gitignore", false),
        ("", false)
    ])
    func unsplit(filename: String, isDirectory: Bool) {
        let parts = NCFilenameParts(filename, isDirectory: isDirectory)

        #expect(parts.title == filename)
        #expect(parts.fileExtension == nil)
    }

    @Test("Bidi attacks keep the real extension and lose their controls", arguments: [
        ("invoice\u{202E}fdp.exe", "invoicefdp", ".exe"),
        ("invoice\u{2067}cod.exe", "invoicecod", ".exe"),
        ("report\u{202D}exe.pdf", "reportexe", ".pdf"),
        ("\u{202E}\u{2066}safe_document\u{2069}cod.exe", "safe_documentcod", ".exe"),
        ("image\u{2066}exe.jpg\u{2069}.png", "imageexe.jpg", ".png"),
        ("x\u{2069}\u{202E}fdp.scr", "xfdp", ".scr")
    ])
    func attacks(filename: String, title: String, fileExtension: String) {
        let parts = NCFilenameParts(filename, isDirectory: false)

        #expect(parts.title == title)
        #expect(parts.fileExtension == fileExtension)
    }

    @Test("Names without a real extension are shown literally")
    func trailingDotSpoof() {
        // pathExtension is empty for a trailing dot, so an RLO could otherwise fake ".pdf" across the dot.
        let parts = NCFilenameParts("invoice\u{202E}fdp.exe.", isDirectory: false)

        #expect(parts.fileExtension == nil)
        #expect(parts.title == "invoicefdp.exe.")
    }

    @Test("Removes every bidi control and nothing else")
    func removingBidiControls() {
        let controls = "\u{061C}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"
        let family = "👨\u{200D}👩\u{200D}👧"

        #expect(NCFilenameParts.removingBidiControls("a" + controls + "b") == "ab")
        #expect(NCFilenameParts.removingBidiControls(family) == family)
        #expect(NCFilenameParts.removingBidiControls("می\u{200C}خواهم") == "می\u{200C}خواهم")
        #expect(NCFilenameParts.removingBidiControls("تقرير.pdf") == "تقرير.pdf")
    }
}
