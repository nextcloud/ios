// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

@MainActor
@Observable
final class NCTeamDetailModel {
    var selectedTab: NCTeamDetailTab = .resources
    private(set) var resources: NCTeamLoadState<NKTeamResource> = .loading
    private(set) var members: NCTeamLoadState<NKTeamMember> = .loading
    private(set) var isOpeningResource = false
    var memberQuery = ""
    var memberAccessFilter: NCTeamAccess?
    var isAddingMember = false

    @ObservationIgnored let team: NKTeam
    @ObservationIgnored let session: NCSession.Session
    @ObservationIgnored private let sceneIdentifier: String
    @ObservationIgnored private var collectivesUserFolder: String?

    /// Invited, requesting or still at level 0: the team's content is not visible yet.
    var isPending: Bool {
        team.initiator?.isPending ?? true
    }

    var isManager: Bool {
        !isPending && team.initiator?.role.isManager == true
    }

    var settingsURL: URL? {
        isManager ? Self.absoluteURL(team.url, urlBase: session.urlBase) : nil
    }

    init(team: NKTeam, session: NCSession.Session, sceneIdentifier: String) {
        self.team = team
        self.session = session
        self.sceneIdentifier = sceneIdentifier
    }

    func load() async {
        async let resourcesLoaded: Void = loadResources()
        async let membersLoaded: Void = loadMembers()

        _ = await (resourcesLoaded, membersLoaded)
    }

    func loadResources() async {
        let result = await NextcloudKit.shared.getTeamResources(teamId: team.id, account: session.account)

        guard result.error == .success else {
            resources = .failed(NCTeamsError.loadTeam(result.error))
            return
        }

        resources = .loaded(Self.ordered(result.resources ?? []))
    }

    func loadMembers() async {
        let result = await NextcloudKit.shared.getTeamMembers(teamId: team.id, account: session.account)

        guard result.error == .success else {
            members = .failed(NCTeamsError.loadTeam(result.error))
            return
        }

        members = .loaded(NCTeamMemberList.ordered(result.members ?? []))
    }

    func retryResources() async {
        resources = .loading

        await loadResources()
    }

    func retryMembers() async {
        members = .loading

        await loadMembers()
    }

    /// Opens the resource natively where possible, otherwise its web page.
    func open(_ resource: NKTeamResource) async {
        guard !isOpeningResource else { return }

        isOpeningResource = true
        defer {
            isOpeningResource = false
        }

        let homeServer = NCUtilityFileSystem().getHomeServer(session: session)
        let target = NCTeamResourceTarget(resource: resource, homeServer: homeServer, urlBase: session.urlBase, userId: session.userId)

        switch target {
        case .file(let fileId):
            if await openFile(fileId: fileId) {
                return
            }

        case .folder(let serverUrl):
            if await openFolder(serverUrl: serverUrl) {
                return
            }

        case .collective(let name):
            if let serverUrl = await collectiveServerUrl(homeServer: homeServer, name: name),
               await openFolder(serverUrl: serverUrl) {
                return
            }

        case .talk(let url):
            if UIApplication.shared.canOpenURL(url) {
                await UIApplication.shared.open(url)
                return
            }

        case .web(let url):
            await UIApplication.shared.open(url)
            return

        case nil:
            return
        }

        if let webURL = Self.absoluteURL(resource.url, urlBase: session.urlBase) {
            await UIApplication.shared.open(webURL)
        }
    }

    private func openFile(fileId: String) async -> Bool {
        let result = await NextcloudKit.shared.getFileFromFileIdAsync(fileId: fileId, account: session.account)

        guard result.error == .success, let file = result.file else { return false }

        let metadata = await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(file)
        await NCManageDatabase.shared.addMetadataAsync(metadata)

        if metadata.directory {
            let serverUrl = NCUtilityFileSystem().createServerUrl(serverUrl: metadata.serverUrl, fileName: metadata.fileName)

            return await openFolder(serverUrl: serverUrl)
        }

        await NCNetworking.shared.openFileView(serverUrl: metadata.serverUrl, metadata: metadata, sceneIdentifier: sceneIdentifier)

        return true
    }

    private func openFolder(serverUrl: String) async -> Bool {
        await NCNetworking.shared.moveInFolder(serverUrl: serverUrl, sceneIdentifier: sceneIdentifier) != nil
    }

    private func collectiveServerUrl(homeServer: String, name: String) async -> String? {
        if collectivesUserFolder == nil {
            let result = await NextcloudKit.shared.getCollectivesUserFolder(account: session.account)

            guard result.error == .success, let path = result.path else { return nil }

            collectivesUserFolder = path
        }

        guard let collectivesUserFolder else { return nil }

        return NCTeamResourceTarget.collectiveServerUrl(homeServer: homeServer, userFolder: collectivesUserFolder, name: name)
    }

    /// Team folders first, the rest in server order.
    nonisolated static func ordered(_ resources: [NKTeamResource]) -> [NKTeamResource] {
        resources.filter { $0.provider.kind == .teamFolder } + resources.filter { $0.provider.kind != .teamFolder }
    }

    /// Resolves a server link, which may be relative to the server address.
    nonisolated static func absoluteURL(_ link: String, urlBase: String) -> URL? {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !link.isEmpty else { return nil }

        if let url = URL(string: link), url.scheme != nil {
            return url
        }

        let base = urlBase.hasSuffix("/") ? urlBase : urlBase + "/"

        return URL(string: link, relativeTo: URL(string: base))?.absoluteURL
    }
}
