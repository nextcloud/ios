// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2018 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
@preconcurrency import NextcloudKit
import RealmSwift

class NCService: NSObject {
    let utilityFileSystem = NCUtilityFileSystem()
    let utility = NCUtility()
    let database = NCManageDatabase.shared
    let global = NCGlobal.shared

    // MARK: -

    public func startRequestServicesServer(account: String, controller: NCMainTabBarController?) async {
        // Ensure the account string is not empty
        guard !account.isEmpty else {
            return
        }

        // Request the server status and continue only if it's valid
        let result = await requestServerStatus(account: account, controller: controller)

        if result {
            // Request server capabilities and cache them
            await requestServerCapabilities(account: account, controller: controller)

            // Download and cache the user's avatar
            await getAvatar(account: account)

            // Attempt to unlock all E2EE keys for the account
            await NCNetworkingE2EE().unlockAll(account: account)

            // Send client-side diagnostic information to the server
            await sendClientDiagnosticsRemoteOperation(account: account)

            // Start a background synchronization task
            await synchronize(account: account)

            // Fetch and display dashboard widgets if available
            await requestDashboardWidget(account: account)
        }
    }

    // MARK: -

    private func requestServerStatus(account: String, controller: NCMainTabBarController?) async -> Bool {
        let serverUrl = NCSession.shared.getSession(account: account).urlBase
        let userId = NCSession.shared.getSession(account: account).userId
        let windowScene = await SceneManager.shared.getWindowScene(controller: controller)

        if serverUrl.isInsecureHTTPURL {
            await showWarningBanner(windowScene: windowScene,
                                    subtitle: "_http_account_insecure_",
                                    systemImage: "lock.slash.fill",
                                    imageAnimation: .none)
        }

        // A banner left by the previously active account doesn't apply to this one.
        await NCClientCertificateBanner.shared.dismiss(windowScene: windowScene, keepingAccount: account)

        let resultServerStatus = await NextcloudKit.shared.getServerStatusAsync(serverUrl: serverUrl, account: account)

        switch resultServerStatus.result {
        case .success(let serverInfo):
            if serverInfo.maintenance {
                return false
            } else if serverInfo.productName.lowercased().contains("owncloud") {
                await showWarningBanner(windowScene: windowScene,
                                        subtitle: "_warning_owncloud_",
                                        systemImage: "xmark.icloud.fill",
                                        imageAnimation: .none)
                return false
            } else if NextcloudVersion(serverInfo.versionMajor) <= .v20 {
                await showWarningBanner(windowScene: windowScene,
                                        subtitle: "_warning_unsupported_",
                                        systemImage: "xmark.icloud.fill",
                                        imageAnimation: .none)
            }
        case .failure(let error):
            await showClientCertificateBannerIfNeeded(for: error, account: account, windowScene: windowScene, isServerStatus: true)

            return false
        }

        let resultUserProfile = await NextcloudKit.shared.getUserMetadataAsync(account: account, userId: userId)

        if resultUserProfile.error == .success,
           let userProfile = resultUserProfile.userProfile,
           userId == userProfile.userId {
            await self.database.setAccountUserProfileAsync(account: resultUserProfile.account, userProfile: userProfile)
            // Keep the name shown in the Files app in step with the profile (display name, e-mail)
            try? await FileProviderDomain().ensureDomainRegistered(account: resultUserProfile.account)

            await NCClientCertificateBanner.shared.dismiss(windowScene: windowScene, onlyAccount: account)

            return true
        } else {
            await showClientCertificateBannerIfNeeded(for: resultUserProfile.error, account: account, windowScene: windowScene, isServerStatus: false)

            return false
        }
    }

    /// These are the first requests when the app opens or the account changes, so a missing or refused certificate shows here before any transfer fails.
    @MainActor
    private func showClientCertificateBannerIfNeeded(for error: NKError, account: String, windowScene: UIWindowScene?, isServerStatus: Bool) {
        guard Self.showsClientCertificateBanner(for: error, isServerStatus: isServerStatus) else { return }

        nkLog(error: "Client certificate error for \(account): \(error.logDescription)")

        NCClientCertificateBanner.shared.show(windowScene: windowScene, account: account, error: error)
    }

    /// - Parameter isServerStatus: Nextcloud never answers `status.php` with 403, so there it comes from a proxy, e.g. Cloudflare, which wants a certificate if it asked for one.
    static func showsClientCertificateBanner(for error: NKError, isServerStatus: Bool) -> Bool {
        error.isClientCertificateError || (isServerStatus && error.kind == .forbidden && error.hostRequestedClientCertificate)
    }

    private func getAvatar(account: String) async {
        let session = NCSession.shared.getSession(account: account)
        let fileName = NCSession.shared.getFileName(urlBase: session.urlBase, user: session.user)
        let fileNameLocalPath = utilityFileSystem.createServerUrl(serverUrl: utilityFileSystem.directoryUserData, fileName: fileName)
        let etagResource = await self.database.getTableAvatarAsync(fileName: fileName)?.etag
        let results = await NextcloudKit.shared.downloadAvatarAsync(user: session.userId,
                                                                    fileNameLocalPath: fileNameLocalPath,
                                                                    sizeImage: NCGlobal.shared.avatarSize,
                                                                    etagResource: etagResource,
                                                                    account: account)

        if results.error == .success,
            let etag = results.etag,
            etag != etagResource {
            await self.database.addAvatarAsync(fileName: fileName, etag: etag)
            NotificationCenter.default.postOnMainThread(name: NCGlobal.shared.notificationCenterReloadAvatar, userInfo: ["error": results.error])
        }
    }

    private func requestDashboardWidget(account: String) async {
        let resultsDashboardWidget = await NextcloudKit.shared.getDashboardWidgetAsync(account: account)
        if resultsDashboardWidget.error == .success,
           let dashboardWidgets = resultsDashboardWidget.dashboardWidgets {
            let catalog = resultsDashboardWidget.responseData?.data.flatMap {
                try? JSONDecoder().decode(DashboardCatalogResponse.self, from: $0)
            }
            await NCManageDatabase.shared.addDashboardWidgetAsync(account: account,
                                                                dashboardWidgets: dashboardWidgets,
                                                                preferredItemAPIVersions: catalog?.preferredItemAPIVersions ?? [:])
            for widget in dashboardWidgets {
                guard let url = URL(string: widget.iconUrl), let fileName = widget.iconClass else { continue }
                let result = await NextcloudKit.shared.downloadPreviewAsync(url: url, account: account)
                guard result.error == .success, let data = result.responseData?.data else { continue }

                let size = CGSize(width: 256, height: 256)
                let image: UIImage?
                if let raster = UIImage(data: data)?.resizeImage(size: size) {
                    image = raster
                } else {
                    image = try? await NCSVGRenderer().renderSVGToUIImage(svgData: data, size: size)
                }

                if let image {
                    let filePath = (utilityFileSystem.directoryUserData as NSString).appendingPathComponent(fileName + ".png")
                    do {
                        try image.pngData()?.write(to: URL(fileURLWithPath: filePath), options: .atomic)
                    } catch {
                        print("Failed to write image to disk: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    private func requestServerCapabilities(account: String, controller: NCMainTabBarController?) async {
        let resultsCapabilities = await NextcloudKit.shared.getCapabilitiesAsync(account: account)

        guard resultsCapabilities.error == .success,
              let data = resultsCapabilities.responseData?.data else {
            return
        }

        await self.database.setDataCapabilities(data: data, account: account)

        // Direct Editing capabilities
        let resultsDirectEditingCapabilities = await NextcloudKit.shared.getDirectEditingCapabilitiesAsync(account: account)

        let directEditingData = resultsDirectEditingCapabilities.error == .success
            ? resultsDirectEditingCapabilities.responseData?.data
            : nil
        await self.database.setDataDirectEditingCapabilities(data: directEditingData, account: account)

        guard let capabilities = await self.database.getCapabilities(account: account) else {
            return
        }

        // Recommendations
        if !capabilities.recommendations {
            await self.database.deleteAllRecommendedFilesAsync(account: account)
        }

        // Theming
        if NCBrandColor.shared.settingThemingColor(account: account, capabilities: capabilities) {
            NotificationCenter.default.postOnMainThread(name: NCGlobal.shared.notificationCenterChangeTheming, userInfo: ["account": account])
        }

        // External file Server
        if capabilities.externalSites {
            let results = await NextcloudKit.shared.getExternalSiteAsync(account: account)

            if results.error == .success {
                await self.database.deleteExternalSitesAsync(account: account)
                for site in results.externalSite {
                    await self.database.addExternalSitesAsync(site, account: account)
                }
            }
        } else {
            await self.database.deleteExternalSitesAsync(account: account)
        }

        // User Status
        if capabilities.userStatusEnabled {
            let results = await NextcloudKit.shared.getUserStatusAsync(account: account)

            if results.error == .success {
                await self.database.setAccountUserStatusAsync(userStatusClearAt: results.clearAt,
                                                              userStatusIcon: results.icon,
                                                              userStatusMessage: results.message,
                                                              userStatusMessageId: results.messageId,
                                                              userStatusMessageIsPredefined: results.messageIsPredefined,
                                                              userStatusStatus: results.status,
                                                              userStatusStatusIsUserDefined: results.statusIsUserDefined,
                                                              account: results.account)
            }
        }

        NotificationCenter.default.postOnMainThread(name: NCGlobal.shared.notificationCenterServerDidUpdate, userInfo: ["account": account])
    }

    // MARK: -

    func synchronize(account: String) async {
        let showHiddenFiles = NCPreferences().getShowHiddenFiles(account: account)
        guard let tblAccount = await self.database.getTableAccountAsync(account: account) else {
            return
        }

        nkLog(tag: self.global.logTagSync, emoji: .start, message: "Synchronize favorite for account: \(account)")

        let resultsFavorite = await NextcloudKit.shared.listingFavoritesAsync(showHiddenFiles: showHiddenFiles, account: account)

        if resultsFavorite.error == .success, let files = resultsFavorite.files {
            let (_, metadatas) = await NCManageDatabaseCreateMetadata().convertFilesToMetadatasAsync(files)
            await self.database.updateMetadatasFavoriteAsync(account: account, metadatas: metadatas)
        }

        // Files already downloading.
        let predicate = NSPredicate(format: "account == %@ AND status IN %@",
                                    account,
                                    self.global.metadataStatusDownloadingAllMode)

        var metadatasInDownload = await self.database.getMetadatasAsync(predicate: predicate, withLimit: nil)

        // Synchronize offline directories.
        let directories = await self.database.getTablesDirectoryAsync(
            predicate: NSPredicate(format: "account == %@ AND offline == true", account),
            sorted: "serverUrl",
            ascending: true
        )

        for directory in directories {
            await NCNetworking.shared.synchronizationDownload(account: account,
                                                              serverUrl: directory.serverUrl,
                                                              userId: tblAccount.userId,
                                                              urlBase: tblAccount.urlBase,
                                                              metadatasInDownload: metadatasInDownload)
        }

        // Refresh downloading metadata after directory synchronization.
        metadatasInDownload = await self.database.getMetadatasAsync(predicate: predicate,
                                                                    withLimit: nil)

        // Synchronize offline files.
        let files = await self.database.getTableLocalFilesAsync(
            predicate: NSPredicate(format: "account == %@ AND offline == true", account)
        )
        let ocIdsInDownload = Set(metadatasInDownload?.map(\.ocId) ?? [])

        for file in files {
            guard let metadata = await self.database.getMetadataFromOcIdAsync(file.ocId),
                  metadata.status == self.global.metadataStatusNormal,
                  await NCNetworking.shared.isFileDifferent(ocId: metadata.ocId,
                                                            fileName: metadata.fileName,
                                                            etag: metadata.etag,
                                                            ocIdsInDownload: ocIdsInDownload,
                                                            userId: metadata.userId,
                                                            urlBase: metadata.urlBase) else {
                continue
            }

            await self.database.setMetadataSessionInWaitDownloadAsync(ocId: metadata.ocId,
                                                                      session: NCNetworking.shared.sessionDownloadBackground,
                                                                      selector: NCGlobal.shared.selectorSynchronizationOffline)
        }
    }

    // MARK: -

    func sendClientDiagnosticsRemoteOperation(account: String) async {
        let capabilities = await NKCapabilities.shared.getCapabilities(for: account)
        guard capabilities.securityGuardDiagnostics,
              await self.database.existsDiagnosticsAsync(account: account) else {
            return
        }

        struct Issues: Codable {
            struct SyncConflicts: Codable {
                var count: Int?
                var oldest: TimeInterval?
            }

            struct VirusDetected: Codable {
                var count: Int?
                var oldest: TimeInterval?
            }

            struct E2EError: Codable {
                var count: Int?
                var oldest: TimeInterval?
            }

            struct Problem: Codable {
                struct Error: Codable {
                    var count: Int
                    var oldest: TimeInterval
                }

                var forbidden: Error?               // NCGlobal.shared.diagnosticProblemsForbidden
                var badResponse: Error?             // NCGlobal.shared.diagnosticProblemsBadResponse
                var uploadServerError: Error?       // NCGlobal.shared.diagnosticProblemsUploadServerError
            }

            var syncConflicts: SyncConflicts
            var virusDetected: VirusDetected
            var e2eeErrors: E2EError
            var problems: Problem?

            enum CodingKeys: String, CodingKey {
                case syncConflicts = "sync_conflicts"
                case virusDetected = "virus_detected"
                case e2eeErrors = "e2ee_errors"
                case problems
            }
        }

        var ids: [ObjectId] = []

        var syncConflicts: Issues.SyncConflicts = Issues.SyncConflicts()
        var virusDetected: Issues.VirusDetected = Issues.VirusDetected()
        var e2eeErrors: Issues.E2EError = Issues.E2EError()

        var problems: Issues.Problem? = Issues.Problem()
        var problemForbidden: Issues.Problem.Error?
        var problemBadResponse: Issues.Problem.Error?
        var problemUploadServerError: Issues.Problem.Error?

        if let results = await self.database.getDiagnosticsAsync(account: account) {
            if let result = results.first(where: { $0.issue == NCGlobal.shared.diagnosticIssueSyncConflicts }) {
                syncConflicts = Issues.SyncConflicts(count: result.counter, oldest: result.oldest)
                ids.append(result.id)
            }

            if let result = results.first(where: { $0.issue == NCGlobal.shared.diagnosticIssueVirusDetected }) {
                virusDetected = Issues.VirusDetected(count: result.counter, oldest: result.oldest)
                ids.append(result.id)
            }

            if let result = results.first(where: { $0.issue == NCGlobal.shared.diagnosticIssueE2eeErrors }) {
                e2eeErrors = Issues.E2EError(count: result.counter, oldest: result.oldest)
                ids.append(result.id)
            }

            let problemResults = results.filter { $0.issue == NCGlobal.shared.diagnosticIssueProblems }
            for result in problemResults {
                switch result.error {
                case NCGlobal.shared.diagnosticProblemsForbidden:
                    if result.counter >= 1 {
                        problemForbidden = Issues.Problem.Error(count: result.counter, oldest: result.oldest)
                        ids.append(result.id)
                    }
                case NCGlobal.shared.diagnosticProblemsBadResponse:
                    if result.counter >= 2 {
                        problemBadResponse = Issues.Problem.Error(count: result.counter, oldest: result.oldest)
                        ids.append(result.id)
                    }
                case NCGlobal.shared.diagnosticProblemsUploadServerError:
                    if result.counter >= 1 {
                        problemUploadServerError = Issues.Problem.Error(count: result.counter, oldest: result.oldest)
                        ids.append(result.id)
                    }
                default:
                    break
                }
            }

            problems = Issues.Problem(forbidden: problemForbidden, badResponse: problemBadResponse, uploadServerError: problemUploadServerError)

            do {
                let issues = Issues(syncConflicts: syncConflicts, virusDetected: virusDetected, e2eeErrors: e2eeErrors, problems: problems)
                let data = try JSONEncoder().encode(issues)
                data.printJson()
                let results = await NextcloudKit.shared.sendClientDiagnosticsRemoteOperationAsync(data: data, account: account)

                if results.error == .success {
                    await self.database.deleteDiagnosticsAsync(account: account, ids: ids)
                }
            } catch {
                print("Error: \(error.localizedDescription)")
            }
        }
    }
}

private struct DashboardCatalogResponse: Decodable {
    struct OCS: Decodable {
        struct Module: Decodable {
            let id: String?
            let itemAPIVersions: [Int]?

            private enum CodingKeys: String, CodingKey {
                case id
                case itemAPIVersions = "item_api_versions"
            }

            var preferredItemAPIVersion: DashboardItemAPIVersion? {
                guard let itemAPIVersions else { return nil }
                if itemAPIVersions.contains(DashboardItemAPIVersion.v2.rawValue) { return .v2 }
                if itemAPIVersions.contains(DashboardItemAPIVersion.v1.rawValue) { return .v1 }
                return .unsupported
            }
        }

        let data: [String: Module]
    }

    let ocs: OCS

    var preferredItemAPIVersions: [String: DashboardItemAPIVersion] {
        ocs.data.values.reduce(into: [:]) { versions, module in
            if let id = module.id {
                versions[id] = module.preferredItemAPIVersion
            }
        }
    }
}
