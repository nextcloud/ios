// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Network
import NextcloudKit
import Testing
@testable import Nextcloud

@Suite("Client certificate challenges")
struct NCNetworkingClientCertificateTests {
    @Test("A client certificate challenge that reaches the app continues without a certificate")
    func continuesWithoutCertificate() {
        let challenge = AuthenticationChallengeSenderStub.challenge(host: "cloud.example.com", authenticationMethod: NSURLAuthenticationMethodClientCertificate)
        var result: (disposition: URLSession.AuthChallengeDisposition, credential: URLCredential?) = (.cancelAuthenticationChallenge, nil)

        NCNetworking().authenticationChallenge(URLSession.shared, didReceive: challenge) { disposition, credential in
            result = (disposition, credential)
        }

        #expect(result.disposition == .performDefaultHandling)
        #expect(result.credential == nil)
    }

    @Test("Cancel reaches an upload still running on a connection a certificate change retired")
    func cancelReachesRetiredConnection() async throws {
        let account = "jane \(UUID().uuidString) https://cloud.example.com"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let silentServer = try NWListener(using: .tcp, on: .any)
        var connections: [NWConnection] = []

        silentServer.newConnectionHandler = { connection in
            connections.append(connection)
            connection.start(queue: .main)
        }

        silentServer.start(queue: .main)

        defer {
            silentServer.cancel()
            connections.forEach { $0.cancel() }
            NextcloudKit.shared.nkCommonInstance.nksessions.remove(account: account)
            try? FileManager.default.removeItem(at: file)
        }

        while silentServer.state != .ready {
            try await Task.sleep(for: .milliseconds(10))
        }

        let port = try #require(silentServer.port?.rawValue)

        try Data(count: 1024).write(to: file)

        NextcloudKit.shared.appendSession(account: account, urlBase: "https://cloud.example.com", user: "jane", userId: "jane", password: "secret", userAgent: "Test", groupIdentifier: "test")

        let task = await withCheckedContinuation { continuation in
            NextcloudKit.shared.upload(serverUrlFileName: "https://localhost:\(port)/upload", fileNameLocalPath: file.path, account: account, taskHandler: { task in
                continuation.resume(returning: task)
            }, completionHandler: { _, _, _ in })
        }

        // A session doesn't list a task that was created but not started yet.
        while task.state == .suspended {
            try await Task.sleep(for: .milliseconds(10))
        }

        NextcloudKit.shared.resetSessions(account: account)

        let metadata = tableMetadata()
        metadata.ocId = UUID().uuidString
        metadata.account = account
        metadata.sessionTaskIdentifier = task.taskIdentifier

        await NCNetworking.shared.cancelUploadTasks(metadata: metadata)

        for _ in 0..<50 where task.state != .completed {
            try await Task.sleep(for: .milliseconds(100))
        }

        #expect((task.error as? URLError)?.code == .cancelled)
    }
}
