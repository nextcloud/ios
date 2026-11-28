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

    private let clientCertificateQueue = DispatchQueue(
        label: "com.nextcloud.networking.client-certificate",
        attributes: .concurrent
    )
    private var clientCertificateHosts: Set<String> = []

    private typealias LegacyClientCertificate = (data: Data, password: String, host: String)

    /// Kept as one value so a challenge never pairs one account's certificate with another account's host.
    private var legacyClientCertificate: LegacyClientCertificate?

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
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodClientCertificate {
            let host = challenge.protectionSpace.host

            recordClientCertificateRequest(host: host)

            // Continuing without a certificate keeps servers with optional client authentication working.
            if let credential = clientCertificateCredential(host: host) {
                completionHandler(.useCredential, credential)
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
        } else {
            self.checkTrustedChallenge(session, didReceive: challenge, completionHandler: completionHandler)
        }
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

    func request<Value>(_ request: DataRequest, didParseResponse response: AFDataResponse<Value>) { }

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

    func didRequestClientCertificate(host: String) -> Bool {
        guard !host.isEmpty else {
            return false
        }

        return clientCertificateQueue.sync {
            clientCertificateHosts.contains(host.lowercased())
        }
    }

    private func recordClientCertificateRequest(host: String) {
        guard !host.isEmpty else {
            return
        }

        clientCertificateQueue.async(flags: .barrier) {
            self.clientCertificateHosts.insert(host.lowercased())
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
        let certificateSavedPath = (directoryCertificate as NSString).appendingPathComponent("\(host).der")

        guard let trust = protectionSpace.serverTrust,
              let certificates = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let certificate = certificates.first else {
            setCertificateTrustStatus(.untrusted, for: host)
            completionHandler(.performDefaultHandling, nil)
            return
        }

        DispatchQueue.global(qos: .utility).async {
            self.saveX509Certificate(certificate, host: host, directoryCertificate: directoryCertificate)

            let isServerTrusted = SecTrustEvaluateWithError(trust, nil)
            let certificateCopyData = SecCertificateCopyData(certificate)
            let data = CFDataGetBytePtr(certificateCopyData)
            let size = CFDataGetLength(certificateCopyData)
            let certificateData = Data(bytes: data!, count: size)

            let tmpPath = (directoryCertificate as NSString).appendingPathComponent("\(host).tmp")
            try? certificateData.write(to: URL(fileURLWithPath: tmpPath), options: .atomic)

            let trustStatus: NCServerCertificateTrustStatus

            if isServerTrusted {
                trustStatus = .systemTrusted
            } else if let savedData = try? Data(contentsOf: URL(fileURLWithPath: certificateSavedPath)),
                      savedData == certificateData {
                trustStatus = .userTrusted
            } else {
                trustStatus = .untrusted
            }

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

    func activeAccountCertificate(account: String, urlBase: String) {
        let (data, password) = NCPreferences().getClientCertificate(account: account)
        var certificate: LegacyClientCertificate?

        if let data, let host = URL(string: urlBase)?.host?.lowercased() {
            certificate = (data, password ?? "", host)
        }

        // Synchronous, so requests started after an account switch already see its certificate.
        clientCertificateQueue.sync(flags: .barrier) {
            legacyClientCertificate = certificate
        }
    }

    /// The legacy client certificate, only for the server of the account it belongs to.
    private func clientCertificateCredential(host: String) -> URLCredential? {
        let certificate = clientCertificateQueue.sync {
            legacyClientCertificate
        }

        guard let certificate, host.lowercased() == certificate.host else { return nil }

        do {
            let pkcs12 = try PKCS12(pkcs12Data: certificate.data, password: certificate.password, onIncorrectPassword: {
                nkLog(error: "The client certificate password is incorrect.")
            })

            return PKCS12.urlCredential(for: pkcs12)
        } catch {
            nkLog(error: "The client certificate could not be read, continuing without it: \(error)")

            return nil
        }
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
