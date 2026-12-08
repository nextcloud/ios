// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

/// What removing an account does with its client certificate.
enum NCAccountClientIdentityRemoval {
    /// Deletes the certificate, unless it is still bound elsewhere, e.g. to another account.
    case delete

    /// Keeps the certificate for the account's server, so logging in again needs no import.
    case keepForServer

    /// Leaves the certificate bound to the account, for the caller to remove once the server no longer needs it, or else the next launch.
    case deferred
}
