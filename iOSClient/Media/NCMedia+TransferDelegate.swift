// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2025 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import UniformTypeIdentifiers
import NextcloudKit

// MARK: - Transfer Delegate

extension NCMedia: NCTransferDelegate {
    func transferReloadData(serverUrl: String?) {
        Task { [weak self] in
            guard let self else {
                return
            }

            await self.debouncerLoadDataSource.call {
                await self.loadDataSource()
            }
        }

        // The debouncer runs the block in its own task: start the search there and keep it in
        // searchMediaTask, so a filter, sort or account change can still cancel it. A transfer must not
        // cancel a running search, or a long upload would restart it forever: queue another run instead.
        Task { [weak self] in
            guard let self else {
                return
            }

            await self.debouncerSearch.call {
                guard !self.searchMediaInProgress else {
                    self.searchMediaPending = true
                    return
                }
                // A weak reference with its own name: `self` is already strong in this closure.
                self.searchMediaTask = Task { [weak media = self] in
                    await media?.searchMediaUI()
                }
            }
        }
    }

    func transferReloadDataSource(serverUrl: String?, requestData: Bool, status: Int?) {
        // Photos queued for deletion leave the query at once, whatever the server does later:
        // they are taken out now, without waiting for the debouncer.
        let immediate = status == global.metadataStatusWaitDelete
        Task {
            await self.debouncerLoadDataSource.call({
                await self.loadDataSource()
            }, immediate: immediate)
        }
    }

    func transferProgressDidUpdate(progress: Float, totalBytes: Int64, totalBytesExpected: Int64, fileName: String, serverUrl: String) { }

    func transferChange(networkingStatus: String,
                        account: String,
                        fileName: String,
                        serverUrl: String,
                        selector: String?,
                        ocId: String,
                        destination: String?,
                        error: NKError) {
        if networkingStatus == global.networkingStatusDelete ||
            networkingStatus == global.networkingStatusRename ||
            networkingStatus == global.networkingStatusCopyMove ||
            networkingStatus == global.networkingStatusFavorite {
            // A deleted photo was taken out when it was queued; only one the server refused comes back.
            if networkingStatus == global.networkingStatusDelete, error == .success {
                return
            }
            Task {
                await self.debouncerLoadDataSource.call {
                    await self.loadDataSource()
                }
            }
        }
    }
}
