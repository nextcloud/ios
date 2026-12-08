// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

///
/// Throwaway PKCS #12 files of "Test Client", a P-256 certificate issued by "Test Intermediate CA" under "Test Root CA", bundled with both CA certificates.
///
/// The password is "test". ``renewed`` re-signs the same private key with a new serial and validity.
///
enum ClientCertificateFixtures {
    static let password = "test"

    /// SHA-256 of the certificate in ``legacy`` and ``modern``.
    static let fingerprint = "480eebc63da9feda95081a12a5962652ba8675156cdc48eead11998fdc76ae8c"

    static let renewedFingerprint = "f8617fa1b08dddbc854b70a0e5e7f3d9f37cb55feaf4fb2b7d9901f5c465fc47"

    /// 1 January 2126, when the certificate in ``legacy`` and ``modern`` expires.
    static let notValidAfter = Date(timeIntervalSince1970: 4_922_899_200)

    /// Encrypted with RC2 and SHA-1 (`openssl pkcs12 -legacy`), which every supported iOS version reads.
    static var legacy: Data {
        data(legacyBase64)
    }

    /// Encrypted with AES-256 and PBKDF2, OpenSSL 3's default, which iOS reads from version 18 on.
    static var modern: Data {
        data(modernBase64)
    }

    /// The same key and subject as ``legacy``, in a certificate valid from 1 June 2026; legacy encryption.
    static var renewed: Data {
        data(renewedBase64)
    }

    /// ``legacy`` without a password, as older versions stored it when the user entered none.
    static var passwordless: Data {
        data(passwordlessBase64)
    }

    static var readsModernFormat: Bool {
        if #available(iOS 18, *) {
            return true
        }

        return false
    }

    private static func data(_ base64: String) -> Data {
        // swiftlint:disable:next force_unwrapping
        Data(base64Encoded: base64, options: .ignoreUnknownCharacters)!
    }

    private static let legacyBase64 = """
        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
        UAICCAA=
        """

    private static let modernBase64 = """
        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
        """

    private static let renewedBase64 = """
        MIIIBQIBAzCCB8MGCSqGSIb3DQEHAaCCB7QEggewMIIHrDCCBncGCSqGSIb3DQEHBqCCBmgwggZk
        AgEAMIIGXQYJKoZIhvcNAQcBMBwGCiqGSIb3DQEMAQYwDgQIg/QerNhYak8CAggAgIIGMOuuao6W
        RLXUjifkCbUwdXw8ilGK+JUAwtqny5T6UW5eQQ6Gprng1btf/y2kHnkrK9zXjdmxwjK7pOBjzkGU
        j4ZG2dTsIFkqzdzym4Y+UgLPCy/iXh1nfBR/GfPKHvKd/qdHpTludJJG2KZaIKmgp722heSQuPTI
        g98CboWSvtVqt26RwQov+kL7J1mauNlLznubLKPPcAnUe9nt6Hp6YQ+qSRvpO31TKQm2PsuK1B0y
        hLCJ0dc9JZz7FQdD71QkpeZWgjKd7N06sq7aOhUNVc60122DuVEf25yIsREX4jpzVowUnGr9z/du
        q6ObIeyLqKpcI4TvyKeD6S8azjcAgXVA8s/Gongw7afRSDK48XTxj6AlcDqx4UTM0W0RjShYMe1I
        qoqkvO3iJSVdEAb75C8PawfXG5Db1UTlwa5sKH2pu7IWWJKOjcipGnc2JLgnMzEQKoepCYtRgkFn
        K0ZTeE/xsS3vTWqNCkASlqOQ2w+bQh+dHgIdYh9iWqtrBM/tdSJPTkj+BQ+CIR6OwOQ51g059vvs
        7vlu2o9ttXT969+oqzuSs7dikLFqo/9qj/pXg5lt7+PVwMjp6Ln1xDdWa8xVRhclX3g4GGsna+YP
        ZCiZP+U+PvidOmoLY+FFHcFTAYCQ7p97ULKDM7Jzzuz5Xg/MlZEK8V0ZzGHXXb8xkWiP0wP7wHGX
        RmRQB6dMvL3+bTQMbMLDP9HUO8k/uWSbR1ujRNT9EUImL6U2CocG34cB+fFZvH6FSxUizdzrC/EZ
        /7y7OX3iLhRMprh6ZxTSsb5D3UkPEmJPZ2ldTx8Jho7Fc0EOOkNdszAkUE69qhBjC9EFC7aAU5AZ
        zoP4d30oRzDmaDVdl6jqmPRrlPqEqohq10Y3JdT1WKOZc4zqN8Z/xETWrCEMxDKwNofNPbRhqXff
        X7oBvX5CSW10BoDXV3Pt365S6vwQkytJIUd52JGOPji80bE94bjnfdBhbA7Q8IUiyqdnDeDm1mpP
        zLuPmf8zEtGjaNoUNn7q+9p6jbspD4nfo75KMjpFfmygLJcAHqBg81K8JYMf2vWVXaAt1nDS2yI1
        UKnnZKImvWbYlNf/Anem+zDN1Cpg1SIQUl1sh+5ELaEw24GP5ooi0oF9ApJVZdXa5F7YlsLSK2X9
        ol7wYL0G6l69XMBjFccjx3gV4mLUvVnRUYpw7bbBrK7+MiirYEk6XGEqe1OxBDY5aFSFd8pC94Zk
        NeqRcLzr0U+oK6R23DBw1+E86JrnEfM81qbd5xk2dJZegMzJhspMxzHjrfVYW4RdD09tsUdjhbXk
        pOG6NyOntzUvD39MKknK6s1NCS1MnEIxhGnqA1CwGT7YHqxGXyimOKTGWh1QmiJFHhTOXHjDksC1
        9F6tWPLhXuSLDWyYeedg4ineC5sfNuvcz9fRAGRkizqkRY5RRt0aXY3MIrEOBBANCTZNxj6QO+E4
        PjEK6iRBIW1XrpVnrbMEG3jBePPPiHItcSWfky8HG6jn58kNq+QkZTMfMzLz7xDx61pZGCkH88xF
        Xj5O6GOT3LkXMbfqwg41GGXN2Ada6bPT9fcrB0S4orAOhQa4VntyU2GeYPVt9AJZK1ULNxtj9CQJ
        WD5x0TvVP2Dgaa51yTj0H1nL5UQj2iGM+amFZU5gSs6cpkQFXnL9z6H2qdpHL1hS2sWaDtkeOxSZ
        DoJdNXEalsmxgi3Mg7R+P4poQkxBkT8dBfZkczehHYtaxZwhkMIvXgdBZ6xpiOT2xMy0fPiWwbQx
        WvrJF2GYWoyK4BJM5lceTvHsbnjUxb4gkMR1vrvIpYBDY2yRAj8q7v7juY/zikFOm/+Iurbneh/s
        5i+YbZ9oCTccXS+j/mFgCLFAjb7CumfkGmLA850tE46P2WOqqKpQb6yud7K90lSRJnaS/E/WZKKb
        ABBURrwU7R2mNl+30hxjwZHMQjI1R9z3Do8W4xfr0Y8UkETX5pdJqSki9h6VzTyYcD7nPuAM5TBd
        BOEiHk3KfOdbbdXQB+bg4zGr6bTc4uK9a9nGdMAsx0jZiiXDyS02szDtutc0mHXa2ZCv6QVw6BNh
        O+GoSIR8Bv4LtXLSYCqgNpau7MoLLkxiPX8uHOx4nevCxVXsXbCVzDCCAS0GCSqGSIb3DQEHAaCC
        AR4EggEaMIIBFjCCARIGCyqGSIb3DQEMCgECoIG0MIGxMBwGCiqGSIb3DQEMAQMwDgQI8zyrdljX
        xMICAggABIGQpcsL2bDjweONc7dVLNoJrsrL4lLB/j63ZNZYmehD0bb2Hvy27eXPKZMQYb7DDyLP
        EtiFg4FSWATS8c4Bpfg7l8D0/ltEduAAgyzlO22D0+0CKBWgJ7DNXPFQBZZfoq0IP1YySahFwlHI
        oWceI4FwyT36f1JkRgMhZU6g3+klMcimKXKRjIg3qTWdou0rWUZvMUwwIwYJKoZIhvcNAQkVMRYE
        FHDS2OLWWGD8xvxaMQ1quZxzxX8DMCUGCSqGSIb3DQEJFDEYHhYAVABlAHMAdAAgAEMAbABpAGUA
        bgB0MDkwITAJBgUrDgMCGgUABBRvLlMh+Md50ejMSCDNrRfh04XeIAQQkZsXyybREFjwo7jyKiZX
        dAICCAA=
        """

    private static let passwordlessBase64 = """
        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
        """
}
