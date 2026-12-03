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

    @Test("Bidi attacks keep the real extension and the name as stored", arguments: [
        ("invoice\u{202E}fdp.exe", "invoice\u{202E}fdp", ".exe"),
        ("invoice\u{2067}cod.exe", "invoice\u{2067}cod", ".exe"),
        ("report\u{202D}exe.pdf", "report\u{202D}exe", ".pdf"),
        ("\u{202E}\u{2066}safe_document\u{2069}cod.exe", "\u{202E}\u{2066}safe_document\u{2069}cod", ".exe"),
        ("image\u{2066}exe.jpg\u{2069}.png", "image\u{2066}exe.jpg\u{2069}", ".png"),
        ("x\u{2069}\u{202E}fdp.scr", "x\u{2069}\u{202E}fdp", ".scr")
    ])
    func attacks(filename: String, title: String, fileExtension: String) {
        let parts = NCFilenameParts(filename, isDirectory: false)

        #expect(parts.title == title)
        #expect(parts.fileExtension == fileExtension)
    }

    @Test("Names without a real extension stay whole")
    func trailingDot() {
        let parts = NCFilenameParts("invoice\u{202E}fdp.exe.", isDirectory: false)

        #expect(parts.fileExtension == nil)
        #expect(parts.title == "invoice\u{202E}fdp.exe.")
    }
}
