// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Milen
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit

enum PKCS12Error: Error {
    case wrongPasswordError(String)
    case runtimeError(String)
}

class PKCS12 {
    let label: String?
    let keyID: NSData?
    let trust: SecTrust?
    let certChain: [SecCertificate]?
    let identity: SecIdentity?

    /// Creates a PKCS12 instance from a piece of data.
    /// - Parameters:
    ///   - pkcs12Data: the actual data we want to parse.
    ///   - password: he password required to unlock the PKCS12 data.
    public init(pkcs12Data: Data, password: String, onIncorrectPassword: () -> Void) throws {
        let importPasswordOption: NSDictionary = [kSecImportExportPassphrase as NSString: password]
        var items: CFArray?
        let secError: OSStatus = SecPKCS12Import(pkcs12Data as NSData, importPasswordOption, &items)
        if secError == errSecAuthFailed {
            onIncorrectPassword()
            throw PKCS12Error.wrongPasswordError("Wrong password entered")
        }
        guard let theItemsCFArray = items else { throw PKCS12Error.runtimeError("") }
        let theItemsNSArray: NSArray = theItemsCFArray as NSArray
        guard let dictArray = theItemsNSArray as? [[String: AnyObject]] else {
            throw PKCS12Error.runtimeError("")
        }

        label = dictArray.element(for: kSecImportItemLabel)
        keyID = dictArray.element(for: kSecImportItemKeyID)
        trust = dictArray.element(for: kSecImportItemTrust)
        certChain = dictArray.element(for: kSecImportItemCertChain)
        identity = dictArray.element(for: kSecImportItemIdentity)
    }

    static func urlCredential(for pkcs12: PKCS12) -> URLCredential? {
        guard let identity = pkcs12.identity else {
            return nil
        }

        var leaf: SecCertificate?

        SecIdentityCopyCertificate(identity, &leaf)

        let leafData = leaf.map { SecCertificateCopyData($0) as Data }
        let intermediates = pkcs12.certChain?.filter { (SecCertificateCopyData($0) as Data) != leafData } ?? []

        // Without the intermediates iOS can't chain the certificate to a CA the server accepts and sends none.
        // See https://developer.apple.com/documentation/foundation/urlcredential/1418121-init
        return URLCredential(identity: identity, certificates: intermediates.isEmpty ? nil : intermediates, persistence: .none)
    }
}

private extension Array where Element == [String: AnyObject] {
    func element<T>(for key: CFString) -> T? {
        for dictElement in self {
            if let value = dictElement[key as String] as? T {
                return value
            }
        }
        return nil
    }
}
