// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2019 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

#if !EXTENSION_FILE_PROVIDER_EXTENSION
import OpenSSL
import SwiftUI
#endif

import UIKit
import NextcloudKit
import Alamofire

protocol NCTransferDelegate: AnyObject {
    var sceneIdentifier: String { get }

    func transferChange(networkingStatus: String,
                        account: String,
                        fileName: String,
                        serverUrl: String,
                        selector: String?,
                        ocId: String,
                        destination: String?,
                        error: NKError)
    func transferReloadDataSource(serverUrl: String?, requestData: Bool, status: Int?)
    func transferReloadData(serverUrl: String?)
    func transferProgressDidUpdate(progress: Float,
                                   totalBytes: Int64,
                                   totalBytesExpected: Int64,
                                   fileName: String,
                                   serverUrl: String)
}

enum NCServerCertificateTrustStatus: Sendable {
    case systemTrusted
    case userTrusted
    case untrusted
}

class NCNetworking: @unchecked Sendable, NextcloudKitDelegate {
    static let shared = NCNetworking()

    struct FileNameServerUrl: Hashable {
        var fileName: String
        var serverUrl: String
    }

    let sessionDownload = NextcloudKit.shared.nkCommonInstance.identifierSessionDownload
    let sessionDownloadBackground = NextcloudKit.shared.nkCommonInstance.identifierSessionDownloadBackground
    let sessionDownloadBackgroundExt = NextcloudKit.shared.nkCommonInstance.identifierSessionDownloadBackgroundExt

    let sessionUpload = NextcloudKit.shared.nkCommonInstance.identifierSessionUpload
    let sessionUploadBackground = NextcloudKit.shared.nkCommonInstance.identifierSessionUploadBackground
    let sessionUploadBackgroundWWan = NextcloudKit.shared.nkCommonInstance.identifierSessionUploadBackgroundWWan
    let sessionUploadBackgroundExt = NextcloudKit.shared.nkCommonInstance.identifierSessionUploadBackgroundExt

    let utilityFileSystem = NCUtilityFileSystem()
    let global = NCGlobal.shared
    let backgroundSession = NKBackground(nkCommonInstance: NextcloudKit.shared.nkCommonInstance)
    let nkComm = NextcloudKit.shared.nkCommonInstance

    private let certificateTrustStatusQueue = DispatchQueue(
        label: "com.nextcloud.networking.certificate-trust-status",
        attributes: .concurrent
    )
    private var certificateTrustStatuses: [String: NCServerCertificateTrustStatus] = [:]

    var lastReachability: Bool = true
    var networkReachability: NKTypeReachability?

    internal var sceneIdentifier: String = ""
    internal var controller: UIViewController?

    var isOffline: Bool {
        return networkReachability == NKTypeReachability.notReachable || networkReachability == NKTypeReachability.unknown
    }
    var isOnline: Bool {
        return networkReachability == NKTypeReachability.reachableEthernetOrWiFi || networkReachability == NKTypeReachability.reachableCellular
    }

    // Capabilities
    var capabilities = ThreadSafeDictionary<String, NKCapabilities.Capabilities>()

    // Actors
    let transferDispatcher = NCTransferDelegateDispatcher()
    let progressQuantizer = ProgressQuantizer()

#if !EXTENSION
    let metadataDownloadTranfersSuccess = NCMetadataDownloadTranfersSuccess()
    let metadataUploadTranfersSuccess = NCMetadataUploadTranfersSuccess()
#endif

    // MARK: - init

    init() { }

    func setupScene(sceneIdentifier: String, controller: UIViewController?) {
        self.sceneIdentifier = sceneIdentifier
        self.controller = controller
    }

    func authenticationChallenge(_ session: URLSession,
                                 didReceive challenge: URLAuthenticationChallenge,
                                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
#if EXTENSION
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let serverTrust = challenge.protectionSpace.serverTrust {
            let credential = URLCredential(trust: serverTrust)
            completionHandler(.useCredential, credential)
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
#else
        // Client certificate challenges are answered by NextcloudKit from NCClientIdentity.store.
        self.checkTrustedChallenge(session, didReceive: challenge, completionHandler: completionHandler)
#endif
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
#if !EXTENSION
        if let appDelegate = UIApplication.shared.delegate as? AppDelegate, let completionHandler = appDelegate.backgroundSessionCompletionHandler {
            nkLog(debug: "Called urlSessionDidFinishEvents for Background URLSession")
            appDelegate.backgroundSessionCompletionHandler = nil
            completionHandler()
        }
#endif
    }

    func request<Value>(_ request: DataRequest, didParseResponse response: AFDataResponse<Value>) {
#if !EXTENSION
        // Only a new connection proves the certificate is accepted; cached responses and older connections don't.
        guard let statusCode = response.response?.statusCode,
              (200..<300).contains(statusCode),
              let metrics = response.metrics,
              let transaction = metrics.transactionMetrics.last,
              transaction.resourceFetchType == .networkLoad,
              !transaction.isReusedConnection,
              let account = request.request?.value(forHTTPHeaderField: NextcloudKit.shared.nkCommonInstance.headerAccount) else {
            return
        }

        dismissClientCertificateBanner(account: account, requestStartedAt: metrics.taskInterval.start)
#endif
    }

    func certificateTrustStatus(for host: String) -> NCServerCertificateTrustStatus? {
        guard !host.isEmpty else {
            return nil
        }

        return certificateTrustStatusQueue.sync {
            certificateTrustStatuses[host.lowercased()]
        }
    }

    func requiresUserTrustedCertificate(for host: String) -> Bool {
        certificateTrustStatus(for: host) == .userTrusted
    }

    func resetCertificateTrustStatus(for host: String) {
        guard !host.isEmpty else {
            return
        }

        _ = certificateTrustStatusQueue.sync(flags: .barrier) {
            certificateTrustStatuses.removeValue(forKey: host.lowercased())
        }
    }

    private func setCertificateTrustStatus(_ status: NCServerCertificateTrustStatus, for host: String) {
        guard !host.isEmpty else {
            return
        }

        certificateTrustStatusQueue.async(flags: .barrier) {
            self.certificateTrustStatuses[host.lowercased()] = status
        }
    }

    // MARK: - Pinning check

    public func checkTrustedChallenge(_ session: URLSession,
                                      didReceive challenge: URLAuthenticationChallenge,
                                      completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
#if EXTENSION
        DispatchQueue.main.async {
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
               let trust = challenge.protectionSpace.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
        }
#else
        let protectionSpace = challenge.protectionSpace

        guard protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        let directoryCertificate = utilityFileSystem.directoryCertificates
        let host = protectionSpace.host

        guard let trust = protectionSpace.serverTrust,
              let certificates = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let certificate = certificates.first else {
            setCertificateTrustStatus(.untrusted, for: host)
            completionHandler(.performDefaultHandling, nil)
            return
        }

        DispatchQueue.global(qos: .utility).async {
            self.saveX509Certificate(certificate, host: host, directoryCertificate: directoryCertificate)

            // Kept for the trust prompt, which saves it as the host's trusted certificate.
            let tmpPath = (directoryCertificate as NSString).appendingPathComponent("\(host).tmp")
            try? (SecCertificateCopyData(certificate) as Data).write(to: URL(fileURLWithPath: tmpPath), options: .atomic)

            let trustStatus = NCServerTrust.status(of: trust, host: host, directory: directoryCertificate)

            self.setCertificateTrustStatus(trustStatus, for: host)

            DispatchQueue.main.async {
                switch trustStatus {
                case .systemTrusted, .userTrusted:
                    completionHandler(.useCredential, URLCredential(trust: trust))

                case .untrusted:
                    (UIApplication.shared.delegate as? AppDelegate)?.trustCertificateError(host: host)
                    completionHandler(.performDefaultHandling, nil)
                }
            }
        }
        #endif
    }

#if !EXTENSION
    func writeCertificate(host: String) {
        let directoryCertificate = utilityFileSystem.directoryCertificates
        let certificateAtPath = directoryCertificate + "/" + host + ".tmp"
        let certificateToPath = directoryCertificate + "/" + host + ".der"

        if !utilityFileSystem.copyFile(atPath: certificateAtPath, toPath: certificateToPath) {
            nkLog(error: "Write certificare error")
        }
    }

    func saveX509Certificate(_ certificate: SecCertificate, host: String, directoryCertificate: String) {
        let certNamePathTXT = directoryCertificate + "/" + host + ".txt"
        let data: CFData = SecCertificateCopyData(certificate)
        let mem = BIO_new_mem_buf(CFDataGetBytePtr(data), Int32(CFDataGetLength(data)))
        let x509cert = d2i_X509_bio(mem, nil)

        if x509cert == nil {
            nkLog(error: "OpenSSL couldn't parse X509 Certificate")
        } else {
            // save details
            if FileManager.default.fileExists(atPath: certNamePathTXT) {
                do {
                    try FileManager.default.removeItem(atPath: certNamePathTXT)
                } catch { }
            }
            let fileCertInfo = fopen(certNamePathTXT, "w")
            if fileCertInfo != nil {
                let output = BIO_new_fp(fileCertInfo, BIO_NOCLOSE)
                X509_print_ex(output, x509cert, UInt(XN_FLAG_COMPAT), UInt(X509_FLAG_COMPAT))
                BIO_free(output)
            }
            fclose(fileCertInfo)
            X509_free(x509cert)
        }

        BIO_free(mem)
    }
#endif

#if !EXTENSION
    @inline(__always)
    func isInBackground() -> Bool {
       return isAppInBackground
    }
#else
    @inline(__always)
    func isInBackground() -> Bool {
        return false
    }
#endif
}
