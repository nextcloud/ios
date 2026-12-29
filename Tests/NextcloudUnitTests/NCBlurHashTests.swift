// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import Nextcloud

@Suite("BlurHash")
struct NCBlurHashTests {
    /// The example string of https://blurha.sh: 4 × 3 components, the size the server makes.
    private let hash = "LEHV6nWB2yk8pyo0adR*.7kCMdnj"

    @Test("A BlurHash decodes to an image of the size asked for")
    func decodes() throws {
        let image = try #require(NCBlurHash.decode(hash, width: 24, height: 24))

        #expect(image.width == 24)
        #expect(image.height == 24)
    }

    @Test("A string that is not a BlurHash gives no image", arguments: ["", "abc", "LEHV6nWB2yk8pyo0adR*.7kCMdn", "LEHV6nWB2yk8pyo0adR*.7kCMdn "])
    func rejects(_ string: String) {
        #expect(NCBlurHash.decode(string) == nil)
    }

    @Test("The image cache gives no picture without a BlurHash")
    func cacheWithoutHash() {
        #expect(NCImageCache.shared.getBlurhashImage(nil) == nil)
        #expect(NCImageCache.shared.getBlurhashImage("") == nil)
        #expect(NCImageCache.shared.getBlurhashImage(hash) != nil)
    }
}
