// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import Nextcloud

@Suite("Collection view data source update")
struct NCCollectionViewDataSourceUpdateTests {
    private func makeMetadata(_ ocId: String, section: String = "", favorite: Bool = false) -> tableMetadata {
        let metadata = tableMetadata()
        metadata.ocId = ocId
        metadata.fileNameView = ocId
        metadata.section = section
        metadata.favorite = favorite
        return metadata
    }

    @Test("Search results show their local changes and stay in their section")
    func updateKeepsSection() {
        let dataSource = NCCollectionViewDataSource(metadatas: [], isSections: true, searchResults: [])
        dataSource.addSection(metadatas: [makeMetadata("a", section: "Files"), makeMetadata("b", section: "Files")], searchResult: nil)

        // The copy read from the database has the change, but not the section given by the search.
        dataSource.update(with: [makeMetadata("a", favorite: true), makeMetadata("other")])
        dataSource.sortAgain(layoutForView: nil, account: "account")

        let metadatas = dataSource.getMetadatas()
        #expect(metadatas.map(\.ocId) == ["a", "b"])
        #expect(metadatas.first?.favorite == true)
        #expect(metadatas.first?.section == "Files")

        let shown = (0..<dataSource.numberOfItemsInSection(0)).compactMap { dataSource.getMetadata(indexPath: IndexPath(row: $0, section: 0)) }
        #expect(shown.first { $0.ocId == "a" }?.favorite == true)
    }
}
